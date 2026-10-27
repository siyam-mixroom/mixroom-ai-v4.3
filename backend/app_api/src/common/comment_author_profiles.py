"""Ephemeral profile presentation. Never write signed photo URLs into discussion."""
from urllib.parse import urlsplit

from . import config
from .access_period import access_period_active
from .avatar_storage import AvatarStorage, _safe_component
from .users import normalize_avatar_url


def author_presentation(service, actor, context, display, profile):
    display = dict(display)
    if display == {"displayName": "Deleted member"}:
        return {**display, "accessLabel": "Deleted member"}
    try:
        avatar = normalize_avatar_url(profile.get("avatar_url"))
        key = profile.get("avatar_object_key")
        if (config.CLOUD_PROJECT_DOCUMENTS_BUCKET
                and profile.get("avatar_object_bucket") == config.CLOUD_PROJECT_DOCUMENTS_BUCKET
                and isinstance(key, str) and key.startswith(f"profile-avatars/users/{_safe_component(actor)}/")):
            avatar = AvatarStorage().avatar_url(profile)
        parsed = urlsplit(avatar or "")
        if (avatar and len(avatar) <= 2048 and parsed.scheme in {"http", "https"}
                and parsed.hostname and not parsed.username and not parsed.password
                and not any(c.isspace() for c in avatar)):
            display["avatarUrl"] = avatar
    except Exception:
        pass  # Optional photos never fail discussion reads.
    label = "Access unavailable"
    try:
        if context.scope in {"personal", "shared"}:
            if actor == context.binding.get("owner_user_id"):
                label = "Owner"
            elif context.scope == "shared":
                access = service.repository.get_cloud_project_group_access(actor, context.group_id)
                if access.get('can_read'):
                    label = {"owner": "Owner", "editor": "Editor", "viewer": "Viewer"}.get(access.get("role"), "Comment author")
                else:
                    group = service.repository.get_cloud_project_group(context.group_id)
                    label = 'Comment author' if group.get('general_access') == 'anyone' and group.get('share_link_enabled') is True else 'No current access'
        else:
            workspace = service.repository.get_workspace(context.binding["workspace_id"])
            project = service.repository.get_cloud_project(context.project_id)
            # Presentation needs the organization record, not its seat summary.
            # The comments role deliberately cannot query unrelated memberships.
            organization = service.repository._get_cloud_project_record(
                "organization#" + context.binding["organization_id"])
            membership = service.repository.get_membership(context.binding["organization_id"], actor)
            if project.get("group_id"):
                from .cloud_project_permissions import workspace_project_access
                group = service.repository.get_cloud_project_group(project["group_id"])
                grant = service.repository.get_cloud_project_group_grant(project["group_id"], actor)
                access = workspace_project_access(service.repository, actor, project, group, grant,
                    records={"workspace": workspace, "organization": organization, "membership": membership})
                label = ({"owner": "Owner", "editor": "Editor", "viewer": "Viewer"}.get(access["role"], "Comment author")
                    if access["can_read"] else "No current access")
                return {**display, "accessLabel": label}
            active = (membership.get("user_id") == actor and membership.get("status") == "active"
                      and access_period_active(membership))
            owner = actor in (project.get("user_id"), workspace.get("user_id"))
            visible = (service.repository._workspace_visible_to_user(workspace, organization=organization, user_id=actor)
                       and service.repository._project_visible_to_user(project, workspace=workspace, user_id=actor))
            if not visible or not active and (not owner or organization.get("plan_code") == "education"):
                label = "No current access"
            elif owner:
                label = "Owner"
            else:
                label = "Team administrator" if membership.get("role") in {"owner", "admin", "manager"} else "Team member"
    except Exception:
        pass  # A label is descriptive, never permission authority.
    return {**display, "accessLabel": label}
