"""Opt-in publication. Status/closure remain usable during a disable."""
import logging
from urllib.parse import unquote

from common import config
from common.auth import json_response
from common.app_auth_tokens import AppAuthTokenError
from common.cloud_project_destinations import identifier
from common.cloud_project_downloads import DownloadError
from common.cloud_project_owner_uploads import CloudProjectOwnerUploads
from common.cloud_project_quota import CloudQuotaContention
from common.cloud_upload_errors import UploadError, UploadDenied, UploadMissing
from common.collaboration_repository import CollaborationRepository
from common.events import parse_json_body, RequestBodyError
from common.repository import BillingRepository

repo, accounts = CollaborationRepository(), BillingRepository()
log = logging.getLogger(__name__)


def handler(event, context):
    code = "AUTHORIZED"
    try:
        path = str(event.get("rawPath") or event.get("path") or "")
        parts = path.split("/")
        method = str(event.get("httpMethod") or ((event.get("requestContext") or {}).get("http") or {}).get("method") or "").upper()
        if len(parts) not in {5, 6, 7} or parts[1:3] != ["v1", "cloud-projects"] or parts[4] != "upload-sessions":
            raise UploadMissing("NOT_FOUND", "Unknown upload route.")
        project = identifier(unquote(parts[3]))
        operation = identifier(unquote(parts[5])) if len(parts) > 5 else None
        if operation is not None and len(operation) > 128:
            raise UploadError("INVALID_REQUEST", "Upload operation IDs must be at most 128 characters.", 400)
        initialize = len(parts) == 5 and method == "POST"
        complete = len(parts) == 7 and parts[6] == "complete" and method == "POST"
        abort = len(parts) == 7 and parts[6] == "abort" and method == "POST"
        status = len(parts) == 6 and method == "GET"
        if not any((initialize, complete, abort, status)):
            raise UploadMissing("NOT_FOUND", "Unknown upload route.")
        headers = {str(k).lower(): str(v) for k, v in (event.get("headers") or {}).items()}
        uploads = CloudProjectOwnerUploads(repo, accounts, headers.get("authorization", ""))
        if (initialize or complete) and not config.CLOUD_PROJECT_UPLOAD_SESSIONS_ENABLED:
            raise UploadError("PUBLICATION_DISABLED", "Cloud publication is temporarily disabled. Your local work is kept.", 503)
        if initialize:
            payload = parse_json_body(event, max_bytes=65536)
            op = payload.get("operation_id") if isinstance(payload, dict) else None
            if not isinstance(op, str) or len(op) > 128 or identifier(op) != op:
                raise UploadError("INVALID_REQUEST", "Use a valid upload operation ID.", 400)
            result = uploads.initialize(project, payload)
        else:
            if method == "POST" and event.get("body") and parse_json_body(event, max_bytes=4096) != {}:
                raise UploadError("INVALID_REQUEST", "This upload action takes no additional fields.", 400)
            result = (uploads.complete if complete else uploads.abort if abort else uploads.status)(project, operation)
        response = json_response(200, result, headers={"Cache-Control": "private, no-store"})
    except AppAuthTokenError:
        code = "AUTHENTICATION_REQUIRED"
        response = json_response(401, {"code": code, "error": "Sign in again to publish this project."})
    except (UploadError, UploadDenied, UploadMissing, DownloadError) as exc:
        code = exc.code
        response = json_response(exc.status, {"code": code, "error": str(exc)})
    except RequestBodyError as exc:
        code = "INVALID_REQUEST"
        response = json_response(exc.status_code, {"code": code, "error": exc.message})
    except (ValueError, PermissionError, FileNotFoundError) as exc:
        code = getattr(exc, "code", "UPLOAD_UNAVAILABLE")
        status = getattr(exc, "status", 503)
        response = json_response(status, {"code": code, "error": str(exc) if hasattr(exc, "code") else "Cloud publication is unavailable. Retry the same save."})
    except CloudQuotaContention:
        code = "UPLOAD_CONTENTION"
        response = json_response(503, {"code": code, "error": "Cloud storage is busy. Retry this save."}, headers={"Retry-After": "2"})
    except Exception:
        code = "UPLOAD_UNAVAILABLE"
        response = json_response(503, {"code": code, "error": "Cloud publication is unavailable. Retry the same save."})
    log.info("cloud_project_upload", extra={"request_id": str((event.get("requestContext") or {}).get("requestId") or "")[:128],
        "status": response["statusCode"], "outcome_code": code})
    return response
