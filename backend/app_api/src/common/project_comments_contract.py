"""Bounded comment operations; portable fields match the local v1 document."""
from __future__ import annotations

from datetime import datetime, timezone
from decimal import Decimal
import hashlib
import json
import math
import re
from uuid import UUID, uuid5, NAMESPACE_URL

MESSAGE_SCALARS = 4000
MESSAGE_BYTES = 16 * 1024
CONTEXT_BYTES = 32 * 1024
DOCUMENT_BYTES = 8 * 1024 * 1024
MAX_THREADS = 1000
MAX_MESSAGES = 10000
REQUEST_BYTES = 64 * 1024
MAX_INTEGER = 9007199254740991


class CommentError(Exception):
    def __init__(self, status, code, message):
        super().__init__(message)
        self.status, self.code = status, code


def invalid(message="Invalid comment operation."):
    raise CommentError(400, "INVALID_COMMENT", message)


def _number(value):
    if isinstance(value, Decimal):
        return int(value) if value == value.to_integral_value() else float(value)
    raise TypeError("Invalid JSON value")


def encoded(value):
    return json.dumps(value, ensure_ascii=False, allow_nan=False, sort_keys=True,
                      separators=(",", ":"), default=_number).encode("utf-8")


def digest(value):
    return hashlib.sha256(encoded(value)).hexdigest()


def identifier(value, name="identifier"):
    if (not isinstance(value, str) or not value or value != value.strip()
            or re.search(r"[\x00-\x1f\x7f]", value)):
        invalid(f"Invalid {name}.")
    try:
        if len(value.encode("utf-16-le")) > 512:
            invalid(f"Invalid {name}.")
    except UnicodeError:
        invalid(f"Invalid {name}.")
    return value


def uuid(value, name):
    try:
        if not isinstance(value, str) or str(UUID(value)) != value:
            invalid(f"Use a lowercase UUID for {name}.")
    except (ValueError, AttributeError):
        invalid(f"Use a lowercase UUID for {name}.")
    return value


def document_identity(project_id):
    # Grouping a personal project and opening its Frozen members retain this ID.
    canonical = "mixroom:project-comments:v1:" + project_id
    return "DOCUMENT#" + hashlib.sha256(canonical.encode()).hexdigest(), str(uuid5(NAMESPACE_URL, canonical))


def integer(value, minimum=0):
    if isinstance(value, bool) or not isinstance(value, int) or not minimum <= value <= MAX_INTEGER:
        invalid("Invalid comment position or counter.")


def _finite(value):
    try:
        return math.isfinite(value)
    except OverflowError:
        return False


def number(value, minimum=0, *, positive=False):
    if (isinstance(value, bool) or not isinstance(value, (int, float))
            or not _finite(value)
            or value < minimum or positive and value == 0):
        invalid("Invalid comment source position or tempo.")


def _json_tree(value, depth=0):
    if depth > 16:
        invalid("Comment context is nested too deeply.")
    if isinstance(value, dict):
        if not all(isinstance(key, str) for key in value):
            invalid()
        for child in value.values():
            _json_tree(child, depth + 1)
    elif isinstance(value, list):
        for child in value:
            _json_tree(child, depth + 1)
    elif isinstance(value, (int, float)) and not isinstance(value, bool) and not _finite(value):
        invalid("Comment facts must contain finite numbers.")
    elif value is not None and not isinstance(value, (str, bool, int, float)):
        invalid()


def operation_request(payload):
    operation = payload.get("type") if isinstance(payload, dict) else None
    if not isinstance(operation, str):
        invalid("Unsupported comment operation.")
    required = {"operation_id", "type", "thread_id"}
    optional = set()
    if operation in {"import_thread", "import_reply"}:
        required |= {"message_id", "source_document_id", "historical_message"}
        if operation == "import_thread":
            required |= {"anchor", "creation_context", "historical_thread"}
    elif operation in {"create_thread", "add_reply"}:
        required |= {"message_id", "text"}
        optional = {"original_language", "created_at_utc"}
        if operation == "create_thread":
            required |= {"anchor", "creation_context"}
    elif operation in {"set_resolved", "delete_thread", "move_thread"}:
        required |= {"expected_thread_version"}
        if operation == "set_resolved":
            required |= {"resolved"}
        elif operation == "move_thread":
            required |= {"location_anchor"}
    elif operation in {"edit_message", "delete_message"}:
        required |= {"message_id", "expected_message_version"}
        if operation == "edit_message":
            required |= {"text"}
            optional = {"original_language"}
    else:
        invalid("Unsupported comment operation.")
    if (not isinstance(payload, dict) or set(payload) - required - optional or required - set(payload)
            or payload.get("type") != operation):
        invalid()
    _json_tree(payload)
    try:
        if len(encoded(payload)) > REQUEST_BYTES:
            invalid("Comment request is too large.")
    except (ValueError, TypeError, UnicodeError, OverflowError, RecursionError):
        invalid("Comment information must be valid finite JSON.")
    for key in ("operation_id", "thread_id"):
        uuid(payload[key], key)
    if operation in {"import_thread", "import_reply"}:
        return _import_request(payload)
    if operation in {"set_resolved", "delete_thread", "move_thread"}:
        integer(payload["expected_thread_version"], 1)
        if operation == "set_resolved" and not isinstance(payload["resolved"], bool):
            invalid("Comment resolution must be true or false.")
        if operation == "move_thread":
            _anchor(payload["location_anchor"])
        return json.loads(encoded(payload))
    uuid(payload["message_id"], "message_id")
    if operation in {"edit_message", "delete_message"}:
        integer(payload["expected_message_version"], 1)
    if operation == "delete_message":
        return json.loads(encoded(payload))
    text = payload["text"]
    if (not isinstance(text, str) or not text.strip() or len(text) > MESSAGE_SCALARS
            or len(text.encode("utf-8")) > MESSAGE_BYTES):
        invalid("A comment must contain text within the message limit.")
    if "original_language" in payload and (not isinstance(payload["original_language"], str)
            or len(payload["original_language"]) > 64):
        invalid("Invalid comment language.")
    if "original_language" in payload:
        identifier(payload["original_language"], "comment language")
    date = None
    if "created_at_utc" in payload:
        value = payload["created_at_utc"]
        try:
            date = datetime.fromisoformat(value.replace("Z", "+00:00")) if isinstance(value, str) else None
            if date is None or date.tzinfo is None:
                invalid("Comment creation time requires a timezone.")
        except ValueError:
            invalid("Invalid comment creation time.")
    if operation in {"add_reply", "edit_message"}:
        return _detached_request(payload, date)
    _anchor_context(payload["anchor"], payload["creation_context"])
    return _detached_request(payload, date)


def _anchor(anchor):
    if not isinstance(anchor, dict):
        invalid()
    if anchor.get("type") == "timeline":
        integer(anchor.get("timeUs"))
        if anchor.get("laneRef") is not None:
            identifier(anchor["laneRef"], "lane reference")
    elif anchor.get("type") == "clip":
        identifier(anchor.get("clipRef"), "clip reference")
        position = anchor.get("sourcePosition")
        if not isinstance(position, dict):
            invalid()
        if position.get("unit") == "microseconds":
            integer(position.get("value"))
        elif position.get("unit") == "beats":
            number(position.get("value"))
        else:
            invalid("Invalid clip source unit.")
    else:
        invalid("Invalid comment anchor.")


def _anchor_context(anchor, context):
    _anchor(anchor)
    if not isinstance(context, dict):
        invalid()
    integer(context.get("timeUs"))
    number(context.get("tempo"), positive=True)
    integer(context.get("meterNumerator"), 1)
    integer(context.get("meterDenominator"), 1)
    for key in ("laneRef", "clipRef", "musicRevision", "musicDigest"):
        if context.get(key) is not None:
            identifier(context[key], key)
    for key in ("laneLabel", "clipLabel"):
        if context.get(key) is not None and not isinstance(context[key], str):
            invalid()
    if (context.get("musicRevision") is None and context.get("musicDigest") is None
            or not isinstance(context.get("facts"), dict) or len(encoded(context)) > CONTEXT_BYTES):
        invalid("Comment context needs a music reference and bounded facts.")
    if (anchor["type"] == "clip" and context.get("clipRef") != anchor["clipRef"]
            or anchor["type"] == "timeline" and (context["timeUs"] != anchor["timeUs"]
                or context.get("laneRef") != anchor.get("laneRef") or context.get("clipRef") is not None)):
        invalid("Comment anchor and original context must describe the same point.")


def _utc_time(value):
    try:
        date = datetime.fromisoformat(value.replace("Z", "+00:00")) if isinstance(value, str) else None
        if date is None or date.tzinfo is None:
            invalid("Historical comment times require a timezone.")
        precision = "milliseconds" if date.microsecond % 1000 == 0 else "microseconds"
        return date.astimezone(timezone.utc).isoformat(timespec=precision).replace("+00:00", "Z")
    except (ValueError, OverflowError):
        invalid("Invalid historical comment time.")


def _import_request(payload):
    uuid(payload["message_id"], "message_id")
    uuid(payload["source_document_id"], "source_document_id")
    result = json.loads(encoded(payload))
    message = result["historical_message"]
    required = {"authorRef", "authorDisplaySnapshot", "originalText", "createdAtUtc"}
    optional = {"originalLanguage", "editedAtUtc", "deletedAtUtc", "originMessageId"}
    if not isinstance(message, dict) or required - set(message) or set(message) - required - optional:
        invalid("Invalid historical message fields.")
    identifier(message["authorRef"], "historical author")
    display = message["authorDisplaySnapshot"]
    if (not isinstance(display, dict) or "displayName" not in display or set(display) - {"displayName", "username"}
            or any(not isinstance(value, str) or len(value) > 256 for value in display.values())):
        invalid("Historical author display supports bounded name/username text only.")
    text = message["originalText"]
    if (not isinstance(text, str) or not text.strip() and "deletedAtUtc" not in message
            or len(text) > MESSAGE_SCALARS or len(text.encode("utf-8")) > MESSAGE_BYTES):
        invalid("Invalid historical comment text.")
    if "originalLanguage" in message:
        identifier(message["originalLanguage"], "historical language")
        if len(message["originalLanguage"]) > 64:
            invalid("Invalid historical language.")
    if "originMessageId" in message:
        identifier(message["originMessageId"], "original message")
    for key in ("createdAtUtc", "editedAtUtc", "deletedAtUtc"):
        if key in message:
            message[key] = _utc_time(message[key])
    if result["type"] == "import_thread":
        _anchor_context(result["anchor"], result["creation_context"])
        thread = result["historical_thread"]
        optional = {"resolvedBy", "resolvedAtUtc", "deletedAtUtc", "originDocumentId", "originThreadId", "originMemberRef",
                    "locationUnavailable", "locationAnchor"}
        if (not isinstance(thread, dict) or "status" not in thread or set(thread) - optional - {"status"}
                or not isinstance(thread["status"], str) or thread["status"] not in {"open", "resolved"}
                or (thread["status"] == "resolved") != ("resolvedBy" in thread)
                or (thread["status"] == "resolved") != ("resolvedAtUtc" in thread)):
            invalid("Invalid historical thread state.")
        if "locationUnavailable" in thread and not isinstance(thread["locationUnavailable"], bool):
            invalid("Invalid historical location availability.")
        if "locationAnchor" in thread:
            _anchor(thread["locationAnchor"])
        for key in ("resolvedBy", "originDocumentId", "originThreadId", "originMemberRef"):
            if key in thread:
                identifier(thread[key], key)
        for key in ("resolvedAtUtc", "deletedAtUtc"):
            if key in thread:
                thread[key] = _utc_time(thread[key])
    return result


def _detached_request(payload, date):
    # Detach caller-owned objects; portable bodies are stored as bounded JSON.
    result = json.loads(encoded(payload))
    if date is not None:
        precision = "milliseconds" if date.microsecond % 1000 == 0 else "microseconds"
        result["created_at_utc"] = date.astimezone(timezone.utc).isoformat(timespec=precision).replace("+00:00", "Z")
    return result


def create_request(payload):
    if not isinstance(payload, dict) or payload.get("type") != "create_thread":
        invalid("Expected create_thread.")
    return operation_request(payload)
