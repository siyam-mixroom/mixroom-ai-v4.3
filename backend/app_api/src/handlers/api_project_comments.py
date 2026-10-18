"""Authenticated comment endpoints, isolated from project/music mutations."""
import logging
from urllib.parse import parse_qs, unquote

from common import config
from common.app_auth_tokens import AppAuthTokenError
from common.auth import json_response, verify_app_bearer
from common.cloud_project_comments import CloudProjectComments
from common.cloud_project_downloads import DownloadError
from common.collaboration_repository import CollaborationRepository
from common.events import RequestBodyError, parse_json_body
from common.project_comments_contract import CommentError, REQUEST_BYTES
from common.rate_limits import RequestRateLimiter
from common.repository import BillingRepository

repo, accounts, rate_limiter = CollaborationRepository(), BillingRepository(), RequestRateLimiter()
log = logging.getLogger(__name__)


def _query(event):
    query = event.get("queryStringParameters") or {}
    multi = event.get("multiValueQueryStringParameters") or {}
    if not isinstance(query, dict) or not isinstance(multi, dict):
        raise CommentError(400, "INVALID_REQUEST", "Invalid comments query.")
    raw = event.get("rawQueryString")
    if raw:
        if not isinstance(raw, str):
            raise CommentError(400, "INVALID_REQUEST", "Invalid comments query.")
        values = parse_qs(raw, keep_blank_values=True)
        if any(len(items) != 1 for items in values.values()):
            raise CommentError(400, "INVALID_REQUEST", "Use each comments query parameter once.")
        parsed = {key: items[0] for key, items in values.items()}
        if query and query != parsed:
            raise CommentError(400, "INVALID_REQUEST", "Invalid comments query.")
        query = parsed
    if (set(query) - {"limit", "cursor"} or set(multi) - {"limit", "cursor"}
            or any(not isinstance(value, str) for value in query.values())
            or any(not isinstance(values, list) or len(values) != 1 or query.get(key) != values[0]
                   for key, values in multi.items())):
        raise CommentError(400, "INVALID_REQUEST", "Invalid comments query.")
    return query


def handler(event, context):
    code = "OK"
    try:
        if not config.CLOUD_PROJECT_COMMENTS_ENABLED:
            raise CommentError(503, "COMMENTS_DISABLED", "Cloud comments are not enabled.")
        path = str(event.get("rawPath") or event.get("path") or "")
        parts = path.split("/")
        method = str(event.get("httpMethod") or ((event.get("requestContext") or {}).get("http") or {}).get("method") or "").upper()
        if (parts[:3] != ["", "v1", "cloud-projects"] or len(parts) not in {5, 6}
                or parts[4] != "comments" or not parts[3]
                or not (len(parts) == 5 and method == "GET"
                        or len(parts) == 6 and parts[5] == "operations" and method == "POST")):
            raise CommentError(404, "NOT_FOUND", "Unknown comments route.")
        headers = {str(key).lower(): str(value) for key, value in (event.get("headers") or {}).items()}
        claims = verify_app_bearer(headers.get("authorization", ""))
        if rate_limiter is not None:
            decision = rate_limiter.enforce(scope_key=f"project_comments:{method}:{claims['sub']}",
                limit=120, window_seconds=60)
            if not decision.allowed:
                return json_response(429, {"code": "COMMENTS_RATE_LIMITED", "error": "Please retry comments shortly."},
                    headers={"Retry-After": str(decision.retry_after_seconds), "Cache-Control": "private, no-store"})
        comments = CloudProjectComments(repo, accounts)
        options = {"share_token": headers.get("x-mixroom-share-token")}
        project_id = unquote(parts[3])
        query = _query(event)
        if method == "GET":
            result = comments.read(claims["sub"], claims["sid"], project_id,
                limit=query.get("limit", 50), cursor=query.get("cursor"), **options)
        else:
            if query:
                raise CommentError(400, "INVALID_REQUEST", "Comment operations do not accept query parameters.")
            result = comments.mutate(claims["sub"], claims["sid"], project_id,
                parse_json_body(event, max_bytes=REQUEST_BYTES), **options)
        response = json_response(200, result, headers={"Cache-Control": "private, no-store"})
    except AppAuthTokenError:
        code = "AUTHENTICATION_REQUIRED"
        response = json_response(401, {"code": code, "error": "Sign in to access comments."})
    except (CommentError, DownloadError) as exc:
        code = exc.code
        response = json_response(exc.status, {"code": code, "error": str(exc)})
    except RequestBodyError as exc:
        code = "INVALID_REQUEST"
        response = json_response(exc.status_code, {"code": code, "error": exc.message})
    except (RecursionError, UnicodeError):
        code = "INVALID_COMMENT"
        response = json_response(400, {"code": code, "error": "Comment information must be bounded, valid JSON."})
    except Exception:
        code = "COMMENTS_UNAVAILABLE"
        response = json_response(503, {"code": code, "error": "Comments are unavailable. Retry with the same operation ID."})
    # No comment bodies, factual context, tokens or account details in logs.
    log.info("project_comments", extra={"status": response["statusCode"], "outcome_code": code})
    return response
