import copy
import importlib
import json
import unittest
from unittest import mock
from uuid import uuid4

import support  # noqa: F401

contract = importlib.import_module("common.project_comments_contract")
handler = importlib.import_module("src.handlers.api_project_comments")


def create_payload(**changes):
    return {"operation_id": str(uuid4()), "type": "create_thread", "thread_id": str(uuid4()),
        "message_id": str(uuid4()), "text": "이 부분의 드럼을 조절해주세요 🎵", "original_language": "ko",
        "created_at_utc": "2026-10-15T09:00:00.000Z",
        "anchor": {"type": "clip", "clipRef": "drums-1", "sourcePosition": {"unit": "microseconds", "value": 1500000}},
        "creation_context": {"timeUs": 1500000, "clipRef": "drums-1", "laneRef": "1", "laneLabel": "Drums",
            "tempo": 120, "meterNumerator": 4, "meterDenominator": 4, "musicDigest": "music-v1", "facts": {"gainDb": -3}},
        **changes}


def reply_payload(thread_id, **changes):
    original = create_payload()
    return {key: value for key, value in {**original, "type": "add_reply", "thread_id": thread_id, **changes}.items()
        if key not in {"anchor", "creation_context"}}


def resolution_payload(thread_id, version=1, resolved=True, **changes):
    return {"operation_id": str(uuid4()), "type": "set_resolved", "thread_id": thread_id,
        "expected_thread_version": version, "resolved": resolved, **changes}


def message_change_payload(thread_id, message_id, version=1, *, delete=False, **changes):
    return {"operation_id": str(uuid4()), "type": "delete_message" if delete else "edit_message",
        "thread_id": thread_id, "message_id": message_id, "expected_message_version": version,
        **({} if delete else {"text": "Make the drums clearer. 🎵"}), **changes}


def thread_delete_payload(thread_id, version=1, **changes):
    return {"operation_id": str(uuid4()), "type": "delete_thread", "thread_id": thread_id,
        "expected_thread_version": version, **changes}


def move_payload(thread_id, version=1, **changes):
    return {"operation_id": str(uuid4()), "type": "move_thread", "thread_id": thread_id,
        "expected_thread_version": version, "location_anchor": {"type": "timeline", "timeUs": 2500000}, **changes}


def import_payload(*, reply=False, **changes):
    source = create_payload()
    payload = {"operation_id": source["operation_id"], "type": "import_reply" if reply else "import_thread",
        "thread_id": source["thread_id"], "message_id": source["message_id"],
        "source_document_id": "54b48241-4497-47f5-9fb0-b84f8c1b58b4",
        "historical_message": {"authorRef": "local-author-1", "authorDisplaySnapshot": {"displayName": "민수", "username": "minsu"},
            "originalText": source["text"], "originalLanguage": "ko", "createdAtUtc": source["created_at_utc"],
            "originMessageId": "earlier-message"}}
    if not reply:
        payload.update(anchor=source["anchor"], creation_context=source["creation_context"],
            historical_thread={"status": "open", "originThreadId": "earlier-thread", "originMemberRef": "offline-original"})
    return {**payload, **changes}


class ProjectCommentsContractTests(unittest.TestCase):
    def test_clip_timeline_and_midi_preserve_original_context(self):
        for anchor in ({"type": "timeline", "timeUs": 0}, {"type": "timeline", "timeUs": 100, "laneRef": "1"},
                {"type": "clip", "clipRef": "midi-1", "sourcePosition": {"unit": "beats", "value": 2.5}}):
            payload = create_payload(anchor=anchor)
            context = payload["creation_context"]
            if anchor["type"] == "clip":
                context["clipRef"] = anchor["clipRef"]
            else:
                context.update(timeUs=anchor["timeUs"])
                context.pop("clipRef", None)
                context.pop("laneRef", None)
                if "laneRef" in anchor:
                    context["laneRef"] = anchor["laneRef"]
            before = copy.deepcopy(payload)
            parsed = contract.create_request(payload)
            self.assertEqual(json.loads(contract.encoded(parsed)), before)
            parsed["creation_context"]["facts"]["gainDb"] = 10
            self.assertEqual(payload, before)

    def test_scalar_utf8_and_context_limits_keep_human_text_intact(self):
        for text in ("a" * 4000, "🎵" * 4000, "한" * 4000, "  hello\nworld  "):
            self.assertEqual(contract.create_request(create_payload(text=text))["text"], text)
        for text in ("a" * 4001, "🎵" * 4001, "\n \t", "\ud800"):
            with self.subTest(text_length=len(text)), self.assertRaises(contract.CommentError):
                contract.create_request(create_payload(text=text))
        payload = create_payload()
        payload["creation_context"]["facts"] = {"large": "한" * 11000}
        with self.assertRaises(contract.CommentError):
            contract.create_request(payload)

    def test_authorship_roles_and_other_operations_are_not_client_writable(self):
        for changes in ({"actor": "owner"}, {"role": "owner"}, {"document_id": str(uuid4())},
                {"member_ref": "secret"}, {"authorDisplaySnapshot": {"displayName": "Owner"}},
                {"type": "add_reply"}, {"type": "replace_document"}):
            with self.subTest(changes=changes), self.assertRaises(contract.CommentError):
                contract.create_request(create_payload(**changes))

    def test_invalid_ids_positions_dates_and_nonfinite_facts(self):
        cases = [{"operation_id": "not-a-uuid"}, {"thread_id": str(uuid4()).upper()},
            {"created_at_utc": "2026-10-15T09:00:00"}, {"created_at_utc": "bad"},
            {"anchor": {"type": "timeline", "timeUs": True}},
            {"anchor": {"type": "timeline", "timeUs": -1}},
            {"anchor": {"type": "timeline", "timeUs": 9007199254740992}},
            {"anchor": {"type": "clip", "clipRef": "bad\n", "sourcePosition": {"unit": "beats", "value": 0}}}]
        for value in (float("nan"), float("inf"), 10 ** 400):
            context = copy.deepcopy(create_payload()["creation_context"])
            context["facts"]["number"] = value
            cases.append({"creation_context": context})
        for changes in cases:
            with self.subTest(changes=changes), self.assertRaises(contract.CommentError):
                contract.create_request(create_payload(**changes))

    def test_original_music_reference_and_bounded_json_depth_required(self):
        for key in ("musicDigest", "timeUs", "facts"):
            payload = create_payload()
            payload["creation_context"].pop(key)
            with self.subTest(missing=key), self.assertRaises(contract.CommentError):
                contract.create_request(payload)
        payload = create_payload()
        nested = {}
        for _ in range(20):
            nested = {"next": nested}
        payload["creation_context"]["facts"] = nested
        with self.assertRaises(contract.CommentError):
            contract.create_request(payload)

    def test_anchor_and_creation_context_must_describe_the_same_original_point(self):
        for anchor in ({"type": "clip", "clipRef": "another-clip", "sourcePosition": {"unit": "beats", "value": 0}},
                {"type": "timeline", "timeUs": 1500001, "laneRef": "1"},
                {"type": "timeline", "timeUs": 1500000, "laneRef": "another-lane"},
                {"type": "timeline", "timeUs": 1500000, "laneRef": "1"}):
            payload = create_payload(anchor=anchor)
            if anchor["type"] == "timeline" and (anchor["timeUs"] != 1500000 or anchor.get("laneRef") == "another-lane"):
                payload["creation_context"].pop("clipRef")
            with self.subTest(anchor=anchor), self.assertRaises(contract.CommentError):
                contract.create_request(payload)

    def test_original_language_is_a_nonempty_portable_identifier_when_supplied(self):
        for language in ("", " ", " en", "en\n", "en\x00", "a" * 65):
            with self.subTest(language=language), self.assertRaises(contract.CommentError):
                contract.create_request(create_payload(original_language=language))
        for language in ("en", "ko", "zh-Hant", "und"):
            self.assertEqual(contract.create_request(create_payload(original_language=language))["original_language"], language)

    def test_document_identity_is_stable_and_not_account_scoped(self):
        key, document = contract.document_identity("cp-1")
        self.assertEqual(contract.document_identity("cp-1"), (key, document))
        self.assertNotEqual(contract.document_identity("cp-2"), (key, document))
        contract.uuid(document, "document")

    def test_original_creation_time_is_normalized_to_utc_without_losing_precision(self):
        payload = create_payload(created_at_utc="2026-10-15T18:00:00.123456+09:00")
        self.assertEqual(contract.create_request(payload)["created_at_utc"], "2026-10-15T09:00:00.123456Z")
        self.assertEqual(payload["created_at_utc"], "2026-10-15T18:00:00.123456+09:00")

    def test_reply_contract_preserves_original_text_time_and_rejects_authority_or_anchor(self):
        payload = reply_payload(str(uuid4()), created_at_utc="2026-10-16T18:00:00.123456+09:00")
        parsed = contract.operation_request(payload)
        self.assertEqual(parsed["created_at_utc"], "2026-10-16T09:00:00.123456Z")
        self.assertEqual(parsed["text"], payload["text"])
        for changes in ({"anchor": {}}, {"creation_context": {}}, {"actor": "owner"}, {"text": " "},
                {"text": "🎵" * 4001}, {"original_language": ""}, {"message_id": "bad"}, {"thread_id": "bad"}):
            with self.subTest(changes=changes), self.assertRaises(contract.CommentError):
                contract.operation_request({**payload, **changes})
        with self.assertRaises(contract.CommentError):
            contract.create_request(payload)

    def test_resolution_requires_exact_version_and_boolean_without_client_attribution(self):
        for resolved in (True, False):
            payload = resolution_payload(str(uuid4()), resolved=resolved)
            self.assertEqual(contract.operation_request(payload), payload)
        for changes in ({"expected_thread_version": True}, {"expected_thread_version": 0},
                {"expected_thread_version": 1.5}, {"expected_thread_version": 9007199254740992},
                {"resolved": 1}, {"resolved": "false"}, {"resolvedBy": "owner"},
                {"created_at_utc": "2026-10-16T00:00:00Z"}, {"type": []}, {"type": "delete_thread"}):
            with self.subTest(changes=changes), self.assertRaises(contract.CommentError):
                contract.operation_request(resolution_payload(str(uuid4()), **changes))

    def test_message_changes_require_message_version_and_reject_client_authority(self):
        for delete in (True, False):
            payload = message_change_payload(str(uuid4()), str(uuid4()), delete=delete)
            self.assertEqual(contract.operation_request(payload), payload)
            for changes in ({"expected_message_version": 0}, {"expected_message_version": True},
                    {"expected_message_version": 1.5}, {"expected_message_version": 9007199254740992},
                    {"message_id": "bad"}, {"expected_thread_version": 1}, {"authorRef": "owner"},
                    {"editedAtUtc": "2026-10-16T00:00:00Z"}, {"created_at_utc": "2026-10-16T00:00:00Z"}):
                with self.subTest(delete=delete, changes=changes), self.assertRaises(contract.CommentError):
                    contract.operation_request({**payload, **changes})
        for changes in ({"text": " "}, {"text": "🎵" * 4001}, {"original_language": ""}):
            with self.subTest(changes=changes), self.assertRaises(contract.CommentError):
                contract.operation_request(message_change_payload(str(uuid4()), str(uuid4()), **changes))
        for changes in ({"text": "no"}, {"original_language": "en"}):
            with self.subTest(changes=changes), self.assertRaises(contract.CommentError):
                contract.operation_request(message_change_payload(str(uuid4()), str(uuid4()), delete=True, **changes))

    def test_thread_delete_accepts_only_thread_identity_and_expected_version(self):
        payload = thread_delete_payload(str(uuid4()))
        self.assertEqual(contract.operation_request(payload), payload)
        for changes in ({"expected_thread_version": 0}, {"expected_thread_version": True},
                {"message_id": str(uuid4())}, {"resolved": True}, {"moderator": True}):
            with self.subTest(changes=changes), self.assertRaises(contract.CommentError):
                contract.operation_request({**payload, **changes})

    def test_move_requires_an_anchor_and_thread_version_without_rewriting_history(self):
        for anchor in ({"type": "timeline", "timeUs": 0, "laneRef": "1"},
                {"type": "clip", "clipRef": "new-clip", "sourcePosition": {"unit": "beats", "value": 2.5}}):
            payload = move_payload(str(uuid4()), location_anchor=anchor)
            self.assertEqual(contract.operation_request(payload), payload)
            imported = import_payload(historical_thread={"status": "open", "locationAnchor": anchor})
            self.assertEqual(contract.operation_request(imported), imported)
        for changes in ({"expected_thread_version": 0}, {"expected_thread_version": True},
                {"anchor": {}}, {"creation_context": create_payload()["creation_context"]},
                {"location_anchor": None}, {"location_anchor": {"type": "timeline", "timeUs": -1}},
                {"location_anchor": {"type": "clip", "clipRef": "new-clip", "sourcePosition": {"unit": "beats", "value": True}}}):
            with self.subTest(changes=changes), self.assertRaises(contract.CommentError):
                contract.operation_request(move_payload(str(uuid4()), **changes))
        for anchor in (None, {}, {"type": "timeline", "timeUs": -1}):
            with self.subTest(anchor=anchor), self.assertRaises(contract.CommentError):
                contract.operation_request(import_payload(historical_thread={"status": "open", "locationAnchor": anchor}))

    def test_history_import_preserves_context_attribution_and_normalizes_observed_times(self):
        payload = import_payload()
        payload["historical_message"].update(createdAtUtc="2025-01-02T12:00:00.123456+09:00",
            editedAtUtc="2025-01-02T12:01:00+09:00")
        payload["historical_thread"].update(status="resolved", resolvedBy="original-resolver",
            resolvedAtUtc="2025-01-02T12:02:00+09:00")
        original = copy.deepcopy(payload)
        parsed = contract.operation_request(payload)
        self.assertEqual(parsed["historical_message"]["createdAtUtc"], "2025-01-02T03:00:00.123456Z")
        self.assertEqual(parsed["historical_thread"]["resolvedAtUtc"], "2025-01-02T03:02:00.000Z")
        self.assertEqual(parsed["anchor"], payload["anchor"])
        parsed["historical_message"]["authorDisplaySnapshot"]["displayName"] = "Changed"
        self.assertEqual(payload, original)
        reply = import_payload(reply=True)
        self.assertEqual(contract.operation_request(reply), reply)

    def test_history_import_rejects_authority_fields_invalid_shapes_and_unbounded_display(self):
        for changes in ({"source_document_id": "bad"}, {"actor": "owner"}, {"memberRef": "other"},
                {"role": "owner"}, {"historical_message": []}, {"historical_thread": []}):
            with self.subTest(changes=changes), self.assertRaises(contract.CommentError):
                contract.operation_request(import_payload(**changes))
        for changes in ({"authorRef": " "}, {"provenance": "serverVerified"}, {"importedBy": "owner"},
                {"version": 5}, {"serverCreatedAtUtc": "2020-01-01T00:00:00Z"}, {"originalText": " "},
                {"originalText": "🎵" * 4001}, {"originalLanguage": ""}, {"createdAtUtc": "2020-01-01"},
                {"deletedAtUtc": None}, {"authorDisplaySnapshot": {"displayName": "x", "avatarUrl": "https://unsafe.test"}},
                {"authorDisplaySnapshot": {"displayName": "x" * 257}}, {"originMessageId": "bad\n"}):
            payload = import_payload()
            payload["historical_message"].update(changes)
            with self.subTest(changes=changes), self.assertRaises(contract.CommentError):
                contract.operation_request(payload)

    def test_historical_thread_state_is_consistent_and_deleted_messages_remain_bounded(self):
        for unavailable in (True, False):
            payload = import_payload(historical_thread={"status": "open", "locationUnavailable": unavailable})
            self.assertEqual(contract.operation_request(payload)["historical_thread"]["locationUnavailable"], unavailable)
        for state in ({"status": []}, {"status": "resolved"}, {"status": "open", "resolvedBy": "someone"},
                {"status": "open", "resolvedAtUtc": "2020-01-01T00:00:00Z"}, {"status": "open", "creator": "owner"},
                {"status": "resolved", "resolvedBy": " ", "resolvedAtUtc": "2020-01-01T00:00:00Z"},
                {"status": "open", "deletedAtUtc": "bad"},
                *({"status": "open", "locationUnavailable": value} for value in (None, 1, "true", {}, []))):
            with self.subTest(state=state), self.assertRaises(contract.CommentError):
                contract.operation_request(import_payload(historical_thread=state))
        payload = import_payload(reply=True)
        payload["historical_message"].update(originalText="", deletedAtUtc="2020-01-01T00:00:00Z")
        self.assertEqual(contract.operation_request(payload)["historical_message"]["originalText"], "")
        payload["historical_thread"] = {"status": "open"}
        with self.assertRaises(contract.CommentError):
            contract.operation_request(payload)


class ProjectCommentsHandlerTests(unittest.TestCase):
    def setUp(self):
        self.service = mock.Mock()
        self.service.read.return_value = {"entries": [], "revision": 0}
        self.service.mutate.return_value = {"acknowledgement": {"revision": 1}}
        self.authorize = mock.Mock(return_value={"sub": "reader", "sid": "session"})
        for patch in (mock.patch.object(handler.config, "CLOUD_PROJECT_COMMENTS_ENABLED", True),
                mock.patch.object(handler, "CloudProjectComments", return_value=self.service),
                mock.patch.object(handler, "verify_app_bearer", self.authorize),
                mock.patch.object(handler, "rate_limiter", None)):
            patch.start()
            self.addCleanup(patch.stop)

    def request(self, method="GET", path="/v1/cloud-projects/cp-1/comments", **extra):
        return handler.handler({"httpMethod": method, "path": path,
            "headers": {"Authorization": "Bearer verified", "X-Mixroom-Share-Token": "capability"}, **extra}, None)

    def test_disabled_feature_does_not_authenticate_or_touch_storage(self):
        with mock.patch.object(handler.config, "CLOUD_PROJECT_COMMENTS_ENABLED", False):
            response = self.request()
        self.assertEqual(response["statusCode"], 503)
        self.authorize.assert_not_called()
        self.service.read.assert_not_called()

    def test_get_uses_verified_identity_and_private_cache_policy(self):
        response = self.request(queryStringParameters={"limit": "25"})
        self.assertEqual(response["statusCode"], 200)
        self.assertEqual(response["headers"]["Cache-Control"], "private, no-store")
        self.service.read.assert_called_once_with("reader", "session", "cp-1", limit="25", cursor=None, share_token="capability")

    def test_post_forwards_only_the_verified_actor_separately_from_body(self):
        payload = create_payload()
        response = self.request("POST", "/v1/cloud-projects/cp-1/comments/operations", body=json.dumps(payload))
        self.assertEqual(response["statusCode"], 200)
        self.service.mutate.assert_called_once_with("reader", "session", "cp-1", payload, share_token="capability")

    def test_unknown_routes_methods_and_ambiguous_queries_fail_closed(self):
        for extra in ({"queryStringParameters": {"role": "owner"}}, {"rawQueryString": "limit=1&limit=2"},
                {"queryStringParameters": {"limit": "1"}, "rawQueryString": "limit=2"},
                {"queryStringParameters": {"limit": "1"}, "multiValueQueryStringParameters": {"limit": ["1", "2"]}}):
            self.assertEqual(self.request(**extra)["statusCode"], 400)
        self.assertEqual(self.request("DELETE")["statusCode"], 404)
        self.assertEqual(self.request(path="/v1/cloud-projects/cp-1/anything/comments")["statusCode"], 404)
        self.service.read.assert_not_called()

    def test_invalid_json_oversize_and_rate_limit_do_not_call_storage(self):
        for body in ("[1]", "broken", json.dumps({"value": "a" * 65536}),
                '{"value":' + '[' * 2000 + '0}'):
            self.assertIn(self.request("POST", "/v1/cloud-projects/cp-1/comments/operations", body=body)["statusCode"], (400, 413))
        limiter = mock.Mock()
        limiter.enforce.return_value = mock.Mock(allowed=False, retry_after_seconds=17)
        with mock.patch.object(handler, "rate_limiter", limiter):
            response = self.request()
        self.assertEqual(response["statusCode"], 429)
        self.assertEqual(response["headers"]["Retry-After"], "17")
        self.service.mutate.assert_not_called()

    def test_errors_and_logs_never_echo_comment_content_or_internal_exception(self):
        self.service.read.side_effect = RuntimeError("PRIVATE-TEXT SECRET-TOKEN")
        with mock.patch.object(handler.log, "info") as info:
            response = self.request()
        self.assertEqual(response["statusCode"], 503)
        self.assertNotIn("PRIVATE", response["body"])
        self.assertNotIn("SECRET", str(info.call_args))
