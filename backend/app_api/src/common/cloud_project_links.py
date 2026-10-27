"""Revocable account-required View links; no object access or implicit grants."""
from __future__ import annotations

import base64
import hashlib
import hmac
import re
import secrets
from decimal import Decimal
from urllib.parse import urlencode, urlsplit

from botocore.exceptions import BotoCoreError, ClientError

from . import config
from .secrets import get_parameter_string
from .cloud_project_downloads import number
from .cloud_project_permissions import resolve_cloud_project_group_access
from .cloud_project_direct_access import digest, SOURCE_FIELDS
from .cloud_project_sharing import GROUP_FIELDS, SharingError, PUBLIC_PROJECT_FIELDS, _now
from .cloud_project_upload_sessions import PROJECT_STATE_FIELDS, PUBLICATION_RECEIPT_FIELDS, snapshot_condition, condition_failed

TOKEN = re.compile(r"sl1\.([A-Za-z0-9_-]{43})\.([A-Za-z0-9_-]{43})\Z")
LINK_FIELDS = ("general_access", "share_link_enabled", "share_link_id", "share_link_generation", "share_link_hash")
LOCATOR_FIELDS = ("entity_id", "entity_type", "schema_version", "group_id", "owner_user_id", "generation")


def signing_key():
    parameter = config.CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME
    if not parameter:
        raise SharingError(503, "LINK_NOT_CONFIGURED", "Project links are not configured.")
    try:
        key = get_parameter_string(parameter)
    except (BotoCoreError, ClientError, ValueError) as exc:
        raise SharingError(503, "LINK_UNAVAILABLE", "Project links are unavailable. Please retry.") from exc
    if not isinstance(key, str) or len(key.encode()) < 32:
        raise SharingError(503, "LINK_NOT_CONFIGURED", "Project links are not configured.")
    return key.encode()


def token_for(link_id):
    if not isinstance(link_id, str) or not re.fullmatch(r"[A-Za-z0-9_-]{43}", link_id):
        raise SharingError(409, "LINK_STATE_INVALID", "Project link metadata is invalid.")
    mac = hmac.new(signing_key(), b"mixroom:cloud-project-share:v1:" + link_id.encode("ascii"), hashlib.sha256).digest()
    return "sl1." + link_id + "." + base64.urlsafe_b64encode(mac).decode().rstrip("=")


def locator_id(token):
    if not isinstance(token, str) or not TOKEN.fullmatch(token):
        raise SharingError(400, "INVALID_LINK", "This project link is invalid.")
    expected = token_for(TOKEN.fullmatch(token).group(1))
    if not hmac.compare_digest(token, expected):
        raise SharingError(404, "INVALID_LINK", "This project link is no longer available.")
    return "cloud_project_share_link#" + hashlib.sha256(token.encode()).hexdigest()


def link_reference(group):
    return {"locator_id": "cloud_project_share_link#" + group["share_link_hash"],
        "generation": int(group["share_link_generation"])}


def valid_reference(reference):
    generation = reference.get("generation") if isinstance(reference, dict) else None
    if isinstance(generation, bool) or not isinstance(generation, (int, Decimal)):
        return False
    try:
        integer = int(generation)
    except (ValueError, OverflowError):
        return False
    return (isinstance(reference, dict) and set(reference) == {"locator_id", "generation"}
        and isinstance(reference.get("locator_id"), str)
        and re.fullmatch(r"cloud_project_share_link#[0-9a-f]{64}", reference["locator_id"])
        and generation == integer and integer >= 1)


def matches(group, locator, reference):
    return (not group.get("workspace_id") and not group.get("organization_id")
        and valid_reference(reference) and group.get("status") == "active"
        and group.get("share_link_enabled") is True and group.get("share_link_generation") == reference["generation"]
        and locator.get("entity_id") == reference["locator_id"] and locator.get("entity_type") == "cloud_project_share_link"
        and locator.get("schema_version") == 1 and locator.get("generation") == reference["generation"]
        and locator.get("group_id") == group.get("group_id") and locator.get("owner_user_id") == group.get("owner_user_id")
        and isinstance(group.get("share_link_hash"), str)
        and hmac.compare_digest(reference["locator_id"], "cloud_project_share_link#" + group["share_link_hash"]))


def https_link(token, *, branded=False):
    if branded:
        from .cloud_project_destinations import public_link_origin
        try:
            return public_link_origin(config.CLOUD_PROJECT_PUBLIC_LINK_BASE_URL) + "/share#" + token
        except ValueError:
            raise SharingError(503, "LINK_NOT_CONFIGURED", "Project links are not configured.") from None
    base = config.CLOUD_PROJECT_PUBLIC_API_BASE_URL
    parts = urlsplit(base)
    if (parts.scheme != "https" or not parts.netloc or parts.username or parts.password
            or parts.query or parts.fragment or any(c.isspace() for c in base)):
        raise SharingError(503, "LINK_NOT_CONFIGURED", "Project links are not configured.")
    return base.rstrip("/") + "/v1/cloud-projects/share/open?" + urlencode({"token": token})


class CloudProjectLinks:
    def __init__(self, sharing):
        self.sharing, self.repository = sharing, sharing.repository
        self.direct = sharing.direct_access()
        self.table, self.client = sharing.table, sharing.client

    @staticmethod
    def version(group):
        return digest({k: group[k] for k in ("group_id", "owner_user_id", *LINK_FIELDS) if k in group})

    def _settings(self, group):
        if group.get("workspace_id") or group.get("organization_id"):
            raise SharingError(403, "UNSUPPORTED_PROJECT", "Workspace projects support member invitations only.")
        mode = group.get("general_access", "restricted")
        enabled = group.get("share_link_enabled", False)
        if mode not in ("restricted", "anyone") or not isinstance(enabled, bool):
            raise SharingError(409, "LINK_STATE_INVALID", "Project link metadata is invalid.")
        present = "share_link_id" in group
        if present and (not isinstance(group.get("share_link_hash"), str)
                or not re.fullmatch(r"[0-9a-f]{64}", group["share_link_hash"])
                or isinstance(group.get("share_link_generation"), bool)
                or number(group.get("share_link_generation")) < 1
                or not isinstance(group.get("share_link_id"), str)
                or not re.fullmatch(r"[A-Za-z0-9_-]{43}", group["share_link_id"])):
            raise SharingError(409, "LINK_STATE_INVALID", "Project link metadata is invalid.")
        if not present and (enabled or mode != "restricted" or any(k in group for k in LINK_FIELDS[3:])):
            raise SharingError(409, "LINK_STATE_INVALID", "Project link metadata is invalid.")
        return {"group_id": group["group_id"], "owner_user_id": group["owner_user_id"],
            "general_access": mode, "enabled": enabled, "has_link": present,
            "link_version": self.version(group)}

    def _describe(self, group):
        result = self._settings(group)
        result["share_url"] = None
        result["configured"] = bool(config.CLOUD_PROJECT_SHARE_LINK_SIGNING_KEY_PARAMETER_NAME and config.CLOUD_PROJECT_PUBLIC_API_BASE_URL)
        if result["has_link"] and result["enabled"] and result["configured"]:
            token = token_for(group["share_link_id"])
            if hashlib.sha256(token.encode()).hexdigest() != group["share_link_hash"]:
                raise SharingError(503, "LINK_CONFIGURATION_CHANGED", "Project link configuration changed. Please contact support.")
            result["share_url"] = https_link(token)
            # Existing sharing clients require the API-origin URL. Keep it and
            # offer the same capability on the branded host additively.
            if config.CLOUD_PROJECT_PUBLIC_LINK_BASE_URL:
                result["branded_share_url"] = https_link(token, branded=True)
        return result

    def settings(self, caller, group_id):
        return self._describe(self.sharing._owner(caller, group_id))

    def change(self, caller, session, group_id, payload, *, reset=False):
        allowed = {'operation_id', 'expected_link_version'} | (set() if reset else {'general_access', 'enabled'})
        if (not isinstance(payload, dict) or set(payload) != allowed
                or not isinstance(payload.get('operation_id'), str) or not payload['operation_id'].strip()
                or payload['operation_id'] != payload['operation_id'].strip() or len(payload['operation_id']) > 128
                or not isinstance(payload.get('expected_link_version'), str)
                or not re.fullmatch(r'[0-9a-f]{64}', payload['expected_link_version'])
                or not reset and (payload.get('general_access') not in ('restricted', 'anyone')
                    or not isinstance(payload.get('enabled'), bool)
                    or payload['general_access'] == 'anyone' and not payload['enabled'])):
            raise SharingError(400, 'INVALID_REQUEST', 'Use the current link settings and a valid operation ID.')
        self.sharing._owner(caller, group_id)
        key = 'cloud_project_link_operation#' + digest([caller, payload['operation_id']])
        fingerprint = digest({'group_id': group_id, 'reset': reset, **payload})
        new_id = secrets.token_urlsafe(32)
        def receipt():
            row = self.direct._read(key)
            if not row: return None
            if (row.get('entity_type') != 'cloud_project_link_operation' or row.get('schema_version') != 1
                    or row.get('user_id') != caller or row.get('group_id') != group_id or row.get('status') != 'completed'
                    or not isinstance(row.get('result_group'), dict)):
                raise SharingError(409, 'LINK_STATE_INVALID', 'Project link receipt is invalid.')
            if row.get('request_fingerprint') != fingerprint:
                raise SharingError(409, 'OPERATION_ID_CONFLICT', 'Use a new operation ID for different link settings.')
            return {**self._describe(row['result_group']), 'operation_id': payload['operation_id'], 'outcome': row['outcome']}
        for _ in range(3):
            recorded = receipt()
            if recorded is not None: return recorded
            auth = self.direct._auth(caller, session)
            group = self.sharing._owner(caller, group_id)
            settings = self._settings(group)
            if settings['link_version'] != payload['expected_link_version']:
                raise SharingError(409, 'LINK_CHANGED', 'Link settings changed. Refresh and confirm again.')
            if reset and not settings['has_link']:
                raise SharingError(409, 'LINK_NOT_READY', 'Create a project link before resetting it.')
            changed = {**group}
            mode, enabled = (settings['general_access'], settings['enabled']) if reset else (payload['general_access'], payload['enabled'])
            create = reset or not settings['has_link'] and enabled
            actions = []
            if create:
                token = token_for(new_id);https_link(token)
                generation = int(group.get('share_link_generation', 0)) + 1
                changed.update(share_link_id=new_id, share_link_generation=generation,
                    share_link_hash=hashlib.sha256(token.encode()).hexdigest())
                locator = {'entity_id': locator_id(token), 'entity_type': 'cloud_project_share_link', 'schema_version': 1,
                    'group_id': group_id, 'owner_user_id': caller,
                    'generation': generation, 'created_at': _now()}
                actions.append(self.direct._put(locator))
            changed.update(general_access=mode, share_link_enabled=enabled)
            mutation = create or settings['general_access'] != mode or settings['enabled'] != enabled
            if create or enabled and (not settings['enabled'] or mode == 'anyone' and settings['general_access'] != mode):
                from .cloud_project_family import default_project_id, require_prepared
                from .cloud_upload_errors import UploadError
                try:
                    require_prepared(group)
                except UploadError as exc:
                    raise SharingError(exc.status, exc.code, str(exc)) from exc
                actual, source, _, publication = self.sharing.downloads._context(caller, group_id, default_project_id(group))
                if any(actual.get(k) != group.get(k) for k in GROUP_FIELDS):
                    continue
                if group['status'] == 'preparing' and int(group['access_version']) != 0:
                    raise SharingError(409, 'GROUP_NOT_READY', 'This preparing group has prior access activity.')
                actions.extend([self.direct._check(self.table, {'entity_id': source['entity_id']}, source, PROJECT_STATE_FIELDS),
                    self.direct._check(self.table, {'entity_id': publication['entity_id']}, publication, PUBLICATION_RECEIPT_FIELDS)])
                if group['status'] == 'preparing': changed['status'] = 'active'
            if mutation:
                changed.update(access_version=int(group['access_version']) + 1, updated_at=_now())
                condition = snapshot_condition(group, (*GROUP_FIELDS, *LINK_FIELDS))
                fields = {k:v for k,v in changed.items() if group.get(k) != v}
                sets=[]
                for i,(field,value) in enumerate(fields.items()):
                    condition['ExpressionAttributeNames'][f'#u{i}']=field
                    condition.setdefault('ExpressionAttributeValues', {})[f':u{i}']=value
                    sets.append(f'#u{i} = :u{i}')
                actions.append({'Update': {'TableName':self.table.name,'Key':{'entity_id':group['entity_id']},
                    'UpdateExpression':'SET '+', '.join(sets),**condition}})
            else:
                actions.append(self.direct._check(self.table, {'entity_id':group['entity_id']}, group, (*GROUP_FIELDS,*LINK_FIELDS)))
            # Verify URL configuration before committing; receipts contain no raw capability.
            result = self._describe(changed)
            row = {'entity_id':key,'entity_type':'cloud_project_link_operation','schema_version':1,'user_id':caller,
                'group_id':group_id,'status':'completed','request_fingerprint':fingerprint,
                'result_group': {k:changed[k] for k in ('group_id','owner_user_id',*LINK_FIELDS) if k in changed},
                'outcome':'changed' if mutation else 'unchanged','created_at':_now()}
            try:
                self.client.transact_write_items(TransactItems=[*auth,*actions,self.direct._put(row)])
                return {**result,'operation_id':payload['operation_id'],'outcome':row['outcome']}
            except (ClientError,BotoCoreError) as exc:
                recorded=receipt()
                if recorded is not None:return recorded
                if isinstance(exc,ClientError) and (condition_failed(exc) or self.sharing.downloads._retryable(exc)):continue
                raise SharingError(503,'LINK_OUTCOME_UNAVAILABLE','Outcome unavailable. Retry with the same operation ID.') from exc
        raise SharingError(503,'LINK_CONTENTION','Link settings are busy. Retry with the same operation ID.')

    def inspect(self, caller, token):
        key = locator_id(token)
        locator = self.direct._read(key)
        if not locator:
            raise SharingError(404,'INVALID_LINK','This project link is no longer available.')
        group_id = locator.get('group_id')
        if not isinstance(group_id,str) or not group_id or len(group_id)>256:
            raise SharingError(409,'LINK_STATE_INVALID','Project link metadata is invalid.')
        group_head=self.repository.get_cloud_project_group(group_id)
        from .cloud_project_family import default_project_id
        project_id=default_project_id(group_head)
        if not isinstance(project_id,str) or not project_id:
            raise SharingError(404,'INVALID_LINK','This project link is no longer available.')
        reference = {'locator_id':key,'generation':int(locator.get('generation',0))}
        ids=[self.repository._entity_id('cloud_project_group',group_id),self.repository._entity_id('cloud_project',project_id),
            self.repository._cloud_project_grant_entity_id(group_id,caller),key]
        for _ in range(3):
            try:
                rows=self.client.transact_get_items(TransactItems=[{'Get':{'TableName':self.table.name,'Key':{'entity_id':k}}} for k in ids]).get('Responses',[])
                if len(rows)!=4:raise SharingError(503,'LINK_UNAVAILABLE','Project links are unavailable. Please retry.')
                group,source,grant,locator=[r.get('Item') or {} for r in rows]
                if (not matches(group,locator,reference) or not self.direct._valid_source(group,source)):
                    raise SharingError(404,'INVALID_LINK','This project link is no longer available.')
                break
            except ClientError as exc:
                if not self.sharing.downloads._retryable(exc):raise
        else:
            raise SharingError(503,'LINK_CONTENTION','Project links are busy. Please retry.')
        self.sharing._require_owner(group.get('owner_user_id'),group_id,group)
        self.sharing._grant(group_id,caller,grant)
        access=resolve_cloud_project_group_access(caller,group,grant)
        if access['role']=='none' and group.get('general_access')=='anyone':
            access={**access,'role':'viewer','can_read':True,'access_source':'link'}
        else:access['access_source']='direct'
        return group,source,grant,locator,reference,access

    def resolve(self,caller,token,*,include_editor=False):
        group,source,_,_,reference,access=self.inspect(caller,token)
        if access['role']=='none':
            return {'state':'access_required','group_id':group['group_id'],'project_id':source['project_id'],
                'owner_user_id':group['owner_user_id'],'owner_profile':self.sharing._public_profile(group['owner_user_id']),
                'requestable':True,'request':self.direct.mine(caller,group['group_id'])['request']}
        if access['role']=='editor' and not include_editor:
            raise SharingError(409,'UNSUPPORTED_ROLE','Edit access cannot be opened in this build.')
        group,source,access,_=self.sharing.downloads._context(caller,group['group_id'],source['project_id'],share_token=token)
        return {'state':'authorized','cloud_project':{**{k:source[k] for k in PUBLIC_PROJECT_FIELDS if k in source},
            'owner_user_id':group['owner_user_id'],'owner_profile':self.sharing._public_profile(group['owner_user_id']),
            'role':access['role'],'can_write':False,'access_source':access.get('access_source','direct')},'link_reference':reference}
