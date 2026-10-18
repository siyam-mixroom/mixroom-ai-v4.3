"""Keep discussion and private assistance off broad project/producer telemetry."""
import re


def is_comment_capture_key(key):
    normalized = re.sub('[^a-z0-9]', '', str(key).lower())
    return (any(part in normalized for part in ('comment', 'translat', 'assistance'))
            or normalized in {'originaltext', 'authorref', 'authordisplaysnapshot', 'authorprofiles',
                              'savedsuggestions', 'draftsbytarget', 'draftsbymember', 'replydraftsbymember'})


def redact_comment_capture_data(value):
    if isinstance(value, dict):
        return {key: redact_comment_capture_data(child) for key, child in value.items()
                if not is_comment_capture_key(key)}
    if isinstance(value, list):
        return [redact_comment_capture_data(child) for child in value]
    return value
