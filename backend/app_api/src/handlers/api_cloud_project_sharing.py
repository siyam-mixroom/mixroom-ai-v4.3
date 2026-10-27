"""Disabled-by-default invitations/discovery, separate from legacy cloud routes."""
import logging
from urllib.parse import parse_qs, unquote

from common import config
from common.app_auth_tokens import AppAuthTokenError
from common.auth import json_response, verify_app_bearer
from common.cloud_project_downloads import DownloadError
from common.cloud_project_messages import COPY
from common.cloud_project_destinations import identifier, landing, share_landing, accepted_language
from common.cloud_project_sharing import CloudProjectSharing, SharingError
from common.cloud_upload_errors import UploadError
from common.collaboration_repository import CollaborationRepository
from common.events import RequestBodyError, parse_json_body
from common.rate_limits import RequestRateLimiter
from common.repository import BillingRepository

repo, accounts, rate_limiter = CollaborationRepository(), BillingRepository(), RequestRateLimiter()
log = logging.getLogger(__name__)


def _query_flag(event, query, name):
    """Validate only the new opt-in, retaining existing listing parameters."""
    if not isinstance(query, dict):
        raise SharingError(400, "INVALID_REQUEST", "Invalid shared-project query.")
    value = query.get(name, "false")
    raw = event.get("rawQueryString")
    if raw:
        if not isinstance(raw, str):
            raise SharingError(400, "INVALID_REQUEST", "Invalid Editor opt-in.")
        values = parse_qs(raw, keep_blank_values=True).get(name)
        if values is not None:
            if len(values) != 1 or (name in query and values[0] != value):
                raise SharingError(400, "INVALID_REQUEST", f"Use {name} once.")
            value = values[0]
        elif name in query:
            raise SharingError(400, "INVALID_REQUEST", "Invalid Editor opt-in.")
    multi = event.get("multiValueQueryStringParameters") or {}
    if not isinstance(multi, dict):
        raise SharingError(400, "INVALID_REQUEST", "Invalid Editor opt-in.")
    if name in multi:
        values = multi[name]
        if not isinstance(values, list) or len(values) != 1 or values[0] != value:
            raise SharingError(400, "INVALID_REQUEST", f"Use {name} once.")
    if not isinstance(value, str) or value not in {"true", "false"}:
        raise SharingError(400, "INVALID_REQUEST", f"Use {name}=true or false.")
    return value == "true"


def _shared_editor_opt_in(event, query):
    return _query_flag(event, query, "include_editor")

def handler(event, context):
    code = "AUTHORIZED"
    try:
        if not config.CLOUD_PROJECT_SHARING_ENABLED:
            raise SharingError(503, "SHARING_DISABLED", "Project sharing is not enabled.")
        path = str(event.get("rawPath") or event.get("path") or "")
        method = str(event.get("httpMethod") or ((event.get("requestContext") or {}).get("http") or {}).get("method") or "").upper()
        if path in {"/v1/cloud-projects/open", "/v1/cloud-projects/share/open"} and method == "GET":
            if not config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED:
                raise SharingError(503, "INVITATION_LINKS_DISABLED", "Project invitation links are not enabled.")
            query = event.get("queryStringParameters") or {}
            multi = event.get("multiValueQueryStringParameters") or {}
            if (not isinstance(query, dict) or not isinstance(multi, dict)
                    or any(not isinstance(values, list) or len(values) != 1 for values in multi.values())
                    or any(query.get(key) != values[0] for key, values in multi.items())):
                raise SharingError(400, "INVALID_REQUEST", "Invalid project destination.")
            if path.endswith("/share/open") and event.get("rawQueryString"):
                raw = event["rawQueryString"]
                if not isinstance(raw, str):
                    raise SharingError(400, "INVALID_REQUEST", "Invalid project destination.")
                values = parse_qs(raw, keep_blank_values=True)
                if any(len(items) != 1 for items in values.values()):
                    raise SharingError(400, "INVALID_REQUEST", "Use the project link once.")
                parsed = {key: items[0] for key, items in values.items()}
                if query and query != parsed:
                    raise SharingError(400, "INVALID_REQUEST", "Invalid project destination.")
                query = parsed
            language = accepted_language(next((v for k, v in (event.get("headers") or {}).items()
                if str(k).lower() == 'accept-language'), ''))
            return share_landing(query, language) if path.endswith("/share/open") else landing(query, language)
        headers = {str(k).lower(): str(v) for k, v in (event.get("headers") or {}).items()}
        claims = verify_app_bearer(headers.get("authorization", ""))
        sharing = CloudProjectSharing(repo, accounts, rate_limiter)
        direct = sharing.direct_access()
        if path == "/v1/cloud-projects/share/resolve" and method == "POST":
            if not config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED:
                raise SharingError(503, "INVITATION_LINKS_DISABLED", "Project links are not enabled.")
            body = parse_json_body(event, max_bytes=4096)
            if (not isinstance(body, dict) or set(body) - {"share_token", "include_editor"}
                    or not isinstance(body.get("include_editor", False), bool)):
                raise SharingError(400, "INVALID_REQUEST", "Invalid project link request.")
            result = sharing.links().resolve(claims["sub"], body.get("share_token"), include_editor=body.get("include_editor", False))
        elif path.startswith("/v1/cloud-projects/groups/") and "/link" in path:
            if not config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED:
                raise SharingError(503, "INVITATION_LINKS_DISABLED", "Project links are not enabled.")
            parts = path.split("/")
            if len(parts) not in {6, 7} or parts[5] != "link":
                raise SharingError(404, "NOT_FOUND", "Unknown sharing route.")
            group_id = identifier(unquote(parts[4]))
            links = sharing.links()
            if len(parts) == 6 and method == "GET":
                result = links.settings(claims["sub"], group_id)
            elif len(parts) == 6 and method == "PATCH" or len(parts) == 7 and parts[6] == "reset" and method == "POST":
                result = links.change(claims["sub"], claims["sid"], group_id,
                    parse_json_body(event, max_bytes=4096), reset=len(parts) == 7)
            else:
                raise SharingError(404, "NOT_FOUND", "Unknown sharing route.")
        elif path.startswith("/v1/cloud-projects/") and path.endswith("/prepare-sharing") and len(path.split("/")) == 5 and method == "POST":
            if not config.CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED:
                raise SharingError(503, "PUBLICATION_DISABLED", "Cloud preparation is temporarily disabled.")
            result = sharing.prepare_workspace(claims["sub"], claims["sid"], identifier(unquote(path.split("/")[3])),
                parse_json_body(event, max_bytes=4096))
        elif path.startswith("/v1/cloud-projects/groups/") and path.endswith("/visibility") and len(path.split("/")) == 6 and method in {"PUT", "DELETE"}:
            result = sharing.set_shared_visibility(claims["sub"], identifier(unquote(path.split("/")[4])), hidden=method == "PUT")
        elif path == "/v1/cloud-projects/groups/me" and method == "GET":
            query = event.get("queryStringParameters") or {}
            include_editor = _shared_editor_opt_in(event, query)
            include_members = _query_flag(event, query, "include_members")
            include_workspace = _query_flag(event, query, "include_workspace")
            if query.get("view") == "owned":
                result = sharing.families().owned(claims["sub"], limit=query.get("limit", 25),
                    cursor=query.get("cursor"), include_members=include_members,
                    **({"include_workspace": True} if include_workspace else {}))
            elif query.get("view") == "shared":
                result = sharing.shared(claims["sub"], limit=query.get("limit", 25), cursor=query.get("cursor"),
                    include_editor=include_editor, include_members=include_members,
                    **({"include_workspace": True} if include_workspace else {}))
            else:
                raise SharingError(400, "INVALID_REQUEST", "Use view=shared or owned.")
        elif path.startswith("/v1/cloud-projects/groups/") and len(path.split("/")) in {5, 6} and method == "GET" and (len(path.split("/")) == 5 or path.endswith("/members")):
            parts = path.split("/")
            query = event.get("queryStringParameters") or {}
            include_editor = _shared_editor_opt_in(event, query)
            family = sharing.families()
            group_id = identifier(unquote(parts[4]))
            if len(parts) == 5:
                result = family.group(claims["sub"], group_id, include_editor=include_editor,
                    share_token=headers.get("x-mixroom-share-token"))
            else:
                result = family.members(claims["sub"], group_id, limit=query.get("limit", 25), cursor=query.get("cursor"),
                    include_editor=include_editor, share_token=headers.get("x-mixroom-share-token"))
        elif path.startswith("/v1/cloud-projects/groups/") and method == "PATCH" and len(path.split("/")) == 7 and path.split("/")[5] == "members":
            parts = path.split("/")
            result = sharing.families().rename(claims["sub"], claims["sid"], identifier(unquote(parts[4])),
                identifier(unquote(parts[6])), parse_json_body(event, max_bytes=4096))
        elif path.startswith("/v1/cloud-projects/groups/") and method == "DELETE" and (len(path.split("/")) == 5 or len(path.split("/")) == 7 and path.split("/")[5] == "members"):
            parts = path.split("/")
            result = sharing.families().delete(claims["sub"], claims["sid"], identifier(unquote(parts[4])),
                parse_json_body(event, max_bytes=4096), project_id=identifier(unquote(parts[6])) if len(parts) == 7 else None)
        elif path.startswith("/v1/cloud-projects/groups/") and method == "GET" and len(path.split("/")) == 7 and path.split("/")[5] == "members":
            if not config.CLOUD_PROJECT_INVITATION_LINKS_ENABLED:
                raise SharingError(503, "INVITATION_LINKS_DISABLED", "Project invitation links are not enabled.")
            parts = path.split("/")
            query = event.get("queryStringParameters") or {}
            multi = event.get("multiValueQueryStringParameters") or {}
            raw_query = event.get("rawQueryString")
            if raw_query:
                if not isinstance(raw_query, str):
                    raise SharingError(400, "INVALID_REQUEST", "Invalid Editor opt-in.")
                raw_values = parse_qs(raw_query, keep_blank_values=True)
                if any(len(values) != 1 for values in raw_values.values()):
                    raise SharingError(400, "INVALID_REQUEST", "Use include_editor once.")
                parsed_query = {key: values[0] for key, values in raw_values.items()}
                if query and query != parsed_query:
                    raise SharingError(400, "INVALID_REQUEST", "Invalid Editor opt-in.")
                query = parsed_query
            if (not isinstance(query, dict) or not isinstance(multi, dict)
                    or set(query) - {"include_editor"}
                    or not isinstance(query.get("include_editor", "false"), str)
                    or query.get("include_editor", "false") not in {"true", "false"}
                    or set(multi) - {"include_editor"}
                    or any(not isinstance(values, list) or len(values) != 1 for values in multi.values())
                    or ("include_editor" in multi and multi["include_editor"][0] != query.get("include_editor"))):
                raise SharingError(400, "INVALID_REQUEST", "Use include_editor=true or false once.")
            result = sharing.resolve(claims["sub"], identifier(unquote(parts[4])), identifier(unquote(parts[6])),
                include_editor=query.get("include_editor") == "true", share_token=headers.get("x-mixroom-share-token"))
        elif path.startswith("/v1/cloud-projects/groups/") and path.endswith("/grants") and method == "POST":
            parts = path.split("/")
            if len(parts) != 6:
                raise SharingError(404, "NOT_FOUND", "Unknown sharing route.")
            result = sharing.invite(claims["sub"], claims["sid"], parts[4], parse_json_body(event, max_bytes=4096))
        elif path.startswith("/v1/cloud-projects/groups/") and path.endswith("/access") and method == "GET":
            parts = path.split("/")
            if len(parts) != 6:
                raise SharingError(404, "NOT_FOUND", "Unknown sharing route.")
            query = event.get("queryStringParameters") or {}
            result = sharing.access(claims["sub"], unquote(parts[4]), limit=query.get("limit", 25), cursor=query.get("cursor"))
        elif path.startswith("/v1/cloud-projects/groups/") and method in {"PATCH", "POST", "GET"} and "/requests" in path:
            parts = path.split("/")
            if len(parts) not in {6, 7} or parts[5] != "requests":
                raise SharingError(404, "NOT_FOUND", "Unknown sharing route.")
            group_id = identifier(unquote(parts[4]))
            if len(parts) == 6 and method == "POST":
                result = direct.create_request(claims["sub"], claims["sid"], group_id, parse_json_body(event, max_bytes=4096),
                    share_token=headers.get("x-mixroom-share-token"))
            elif len(parts) == 6 and method == "GET":
                query = event.get("queryStringParameters") or {}
                result = direct.pending(claims["sub"], group_id, limit=query.get("limit", 25), cursor=query.get("cursor"))
            elif len(parts) == 7 and parts[6] == "me" and method == "GET":
                result = direct.mine(claims["sub"], group_id)
            elif len(parts) == 7 and method == "PATCH":
                result = direct.decide(claims["sub"], claims["sid"], group_id, unquote(parts[6]), parse_json_body(event, max_bytes=4096))
            else:
                raise SharingError(404, "NOT_FOUND", "Unknown sharing route.")
        elif path.startswith("/v1/cloud-projects/groups/") and method in {"DELETE", "PATCH"}:
            parts = path.split("/")
            if len(parts) != 7 or parts[5] != "grants":
                raise SharingError(404, "NOT_FOUND", "Unknown sharing route.")
            action = sharing.remove if method == "DELETE" else direct.change_role
            result = action(claims["sub"], claims["sid"], unquote(parts[4]), unquote(parts[6]), parse_json_body(event, max_bytes=4096))
        else:
            raise SharingError(404, "NOT_FOUND", "Unknown sharing route.")
        response = json_response(200, result, headers={"Cache-Control": "private, no-store"})
    except AppAuthTokenError:
        code = "AUTHENTICATION_REQUIRED"
        response = json_response(401, {"code": code, "error": "Sign in to access project sharing."})
    except (DownloadError, UploadError) as exc:
        code = exc.code
        response = json_response(exc.status, {"code": code, "error": str(exc)},
                                 headers=exc.headers if isinstance(exc, DownloadError) else None)
    except RequestBodyError as exc:
        code = "INVALID_REQUEST"
        response = json_response(exc.status_code, {"code": code, "error": exc.message})
    except Exception:
        code = "SHARING_UNAVAILABLE"
        response = json_response(503, {"code": code, "error": "Project sharing is unavailable. Please retry."})
    # Public handoff failures contain no project information and follow browser language.
    if str(event.get("rawPath") or event.get("path") or "") in {"/v1/cloud-projects/open", "/v1/cloud-projects/share/open"}:
        language = accepted_language(next((v for k, v in (event.get("headers") or {}).items()
            if str(k).lower() == 'accept-language'), ''))
        key = 'disabled' if code in {'SHARING_DISABLED', 'INVITATION_LINKS_DISABLED'} else 'invalid' if response['statusCode'] == 400 else 'unavailable'
        response = json_response(response['statusCode'], {'code': code, 'error': COPY[language][key]},
            headers={'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer',
                     'Content-Language': language, 'Vary': 'Accept-Language'})
    log.info("cloud_project_sharing", extra={"request_id": str((event.get("requestContext") or {}).get("requestId") or "")[:128],
        "status": response["statusCode"], "outcome_code": code})
    return response
