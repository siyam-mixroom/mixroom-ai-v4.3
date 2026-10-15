"""Gateway-only RPC. This handler never streams bytes or enables sharing."""
import hmac
import logging

from common import config
from common.app_auth_tokens import AppAuthTokenError
from common.auth import json_response, verify_app_bearer
from common.cloud_project_downloads import CloudProjectDownloads, DownloadError
from common.collaboration_repository import CollaborationRepository
from common.events import RequestBodyError, parse_json_body
from common.secrets import get_parameter_string

repo = CollaborationRepository()
log = logging.getLogger(__name__)
GATEWAY_HEADER = "x-mixroom-download-gateway-key"


def handler(event, context):
    code = "AUTHORIZED"
    try:
        if not config.CLOUD_PROJECT_AUTHENTICATED_DOWNLOADS_ENABLED:
            raise DownloadError(503, "DOWNLOADS_DISABLED", "Authenticated cloud downloads are not enabled.")
        method = event.get("httpMethod") or (event.get("requestContext", {}).get("http") or {}).get("method")
        if method != "POST":
            raise DownloadError(405, "METHOD_NOT_ALLOWED", "Use POST.", headers={"Allow": "POST"})
        parameter = config.CLOUD_PROJECT_DOWNLOAD_GATEWAY_KEY_PARAMETER_NAME
        if not parameter:
            raise DownloadError(503, "DOWNLOAD_UNAVAILABLE", "Cloud downloads are unavailable. Please retry.")
        expected = get_parameter_string(parameter)
        if not expected:
            raise DownloadError(503, "DOWNLOAD_UNAVAILABLE", "Cloud downloads are unavailable. Please retry.")
        headers = {str(k).lower(): str(v) for k, v in (event.get("headers") or {}).items()}
        if not hmac.compare_digest(headers.get(GATEWAY_HEADER, "").encode(), expected.encode()):
            raise DownloadError(403, "GATEWAY_REQUIRED", "This endpoint is available only through the download gateway.")
        # Never accept account claims, requestContext, roles, or storage locations
        # from the RPC body. Verify the actual bearer with read-only strong reads.
        caller = verify_app_bearer(headers.get("authorization", ""))["sub"]
        body = parse_json_body(event, max_bytes=16384)
        downloads = CloudProjectDownloads(repo)
        if body.get("action") == "initialize":
            result = downloads.initialize(caller, body.get("group_id"), body.get("project_id"), share_token=headers.get("x-mixroom-share-token"))
        elif body.get("action") == "read":
            result = downloads.authorize(caller, body)
        else:
            raise DownloadError(400, "INVALID_REQUEST", "Invalid download action.")
        response = json_response(200, result)
    except AppAuthTokenError:
        code = "AUTHENTICATION_REQUIRED"
        response = json_response(401, {"code": code, "error": "Sign in to download this project."})
    except DownloadError as exc:
        code = exc.code
        response = json_response(exc.status, {"code": code, "error": str(exc)}, headers=exc.headers)
    except RequestBodyError as exc:
        code = "INVALID_REQUEST"
        response = json_response(exc.status_code, {"code": code, "error": exc.message})
    except Exception:
        code = "DOWNLOAD_UNAVAILABLE"
        # SDK exceptions and URLs can contain private storage identifiers.
        response = json_response(503, {"code": code, "error": "Cloud downloads are unavailable. Please retry."})
    log.info("cloud_project_download_authorization", extra={
        "request_id": str((event.get("requestContext") or {}).get("requestId") or "")[:128],
        "status": response["statusCode"], "outcome_code": code})
    return response
