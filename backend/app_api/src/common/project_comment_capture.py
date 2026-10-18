"""Strict, author-scoped comment capture; not a comment synchronization API."""
from __future__ import annotations

import json
import math
import re
from uuid import UUID

from .project_comments_contract import _anchor_context, _utc_time, identifier, integer, CommentError

MAX_BYTES = 64 * 1024
EVENT_TYPES = {'created', 'replied', 'edited', 'deleted', 'thread_deleted', 'resolved', 'reopened', 'delivered',
               'ai_suggested', 'ai_prepared', 'ai_plan_failed', 'ai_plan_rejected', 'ai_plan_cancelled',
               'ai_applied', 'ai_apply_cancelled', 'ai_apply_failed', 'ai_apply_rejected', 'ai_undone', 'ai_redone'}
_SENSITIVE = re.compile(r'Bearer\s+\S+|(?:file://)?/(?:Users|Library|Applications|System|Volumes|private|var|tmp)/|[A-Za-z]:\\|[^\s@]+@[^\s@]+\.[^\s@]+', re.I)


def _require(ok):
    if not ok:
        raise ValueError('Invalid comment capture event.')


def _keys(value, required=(), optional=()):
    _require(isinstance(value, dict) and set(required) <= value.keys()
             and value.keys() <= set(required) | set(optional))


def _uuid(value):
    _require(isinstance(value, str) and str(UUID(value)) == value)


def _safe_tree(value, depth=0):
    _require(depth <= 12)
    if isinstance(value, dict):
        for key, child in value.items():
            _require(isinstance(key, str))
            _safe_tree(child, depth + 1)
    elif isinstance(value, list):
        _require(len(value) <= 32)
        for child in value:
            _safe_tree(child, depth + 1)
    elif isinstance(value, str):
        _require(not _SENSITIVE.search(value))
    elif isinstance(value, (int, float)) and not isinstance(value, bool):
        _require(math.isfinite(value) and abs(value) <= 9007199254740991)
    else:
        _require(value is None or isinstance(value, bool))


def validate_capture(body):
    try:
        _keys(body, {'schema_version', 'capture_consent', 'event'})
        _require(type(body['schema_version']) is int and body['schema_version'] == 1 and body['capture_consent'] is True)
        event = body['event']
        _keys(event, {'schema_version', 'event_id', 'event_type', 'occurred_at', 'document_id', 'thread_id',
                     'thread_version', 'message_id', 'message_version', 'own_source', 'source_provenance', 'anchor', 'creation_context'},
              {'member_id', 'original_text', 'original_language', 'operation_id', 'delivery', 'server_revision',
               'suggestion_request_id', 'planning_request_id', 'application_id', 'transaction_id', 'output_language',
               'origin_document_id', 'origin_thread_id', 'origin_message_id', 'origin_member_id'})
        _require(type(event['schema_version']) is int and event['schema_version'] == 1)
        _require(isinstance(event['event_type'], str) and event['event_type'] in EVENT_TYPES)
        _uuid(event['event_id'])
        _utc_time(event['occurred_at'])
        for key in ('document_id', 'thread_id', 'message_id', 'member_id', 'transaction_id',
                    'origin_document_id', 'origin_thread_id', 'origin_message_id', 'origin_member_id'):
            if key in event:
                identifier(event[key], key)
        for key in ('thread_version', 'message_version', 'server_revision'):
            if key in event:
                integer(event[key])
        for key in ('operation_id', 'suggestion_request_id', 'planning_request_id', 'application_id'):
            if key in event:
                _uuid(event[key])
        _require(type(event['own_source']) is bool)
        _require(isinstance(event['source_provenance'], str) and event['source_provenance'] in {'local', 'imported', 'serverVerified'})
        _require(not event['own_source'] or event['source_provenance'] != 'imported')
        if 'original_text' in event:
            text = event['original_text']
            _require(event['own_source'] and event['event_type'] in {'created', 'replied', 'edited'}
                     and isinstance(text, str) and bool(text.strip()) and len(text) <= 4000 and len(text.encode('utf-8')) <= 16 * 1024)
        if 'original_language' in event:
            identifier(event['original_language'], 'language')
        if 'output_language' in event:
            _require(isinstance(event['output_language'], str) and event['output_language'] in {'en', 'ko', 'ja'})
        if 'delivery' in event:
            _require(event['delivery'] in {'queued', 'delivered', 'cancelled'})
        anchor, context = event['anchor'], event['creation_context']
        if anchor.get('type') == 'timeline':
            _keys(anchor, {'type', 'timeUs'}, {'laneRef'})
        elif anchor.get('type') == 'clip':
            _keys(anchor, {'type', 'clipRef', 'sourcePosition'})
            _keys(anchor['sourcePosition'], {'unit', 'value'})
        else:
            _require(False)
        _keys(context, {'timeUs', 'tempo', 'meterNumerator', 'meterDenominator', 'facts'},
              {'musicDigest', 'musicRevision', 'clipRef', 'laneRef'})
        _anchor_context(anchor, context)
        facts = context['facts']
        _keys(facts, (), {'musicHasUnsavedChanges', 'labelsTruncated', 'clip'})
        for key in ('musicHasUnsavedChanges', 'labelsTruncated'):
            if key in facts:
                _require(type(facts[key]) is bool)
        if 'clip' in facts:
            clip = facts['clip']
            numeric = {'startUs', 'durationUs', 'trimStartUs', 'trimEndUs', 'midiNoteCount',
                       'sourceTempo', 'gain', 'pitchSemitones'}
            boolean = {'reversed', 'midiNotesOmitted'}
            _keys(clip, (), numeric | boolean | {'kind', 'clipId', 'relevantMidiNotes'})
            for key, value in clip.items():
                if key in numeric:
                    _require(type(value) in {int, float})
                elif key in boolean:
                    _require(type(value) is bool)
                elif key == 'kind':
                    _require(value in {'audio', 'midi'})
                elif key == 'clipId':
                    identifier(value)
                else:
                    _require(isinstance(value, list) and len(value) <= 32)
                    for note in value:
                        _keys(note, {'pitch', 'startBeat', 'lengthBeats', 'velocity'})
                        _require(all(type(v) in {int, float} for v in note.values()))
        _safe_tree(event)
        _require(len(json.dumps(body, ensure_ascii=False, allow_nan=False).encode('utf-8')) <= MAX_BYTES)
        return event
    except (ValueError, TypeError, AttributeError, OverflowError, KeyError, UnicodeError, CommentError):
        raise ValueError('Invalid comment capture event.') from None
