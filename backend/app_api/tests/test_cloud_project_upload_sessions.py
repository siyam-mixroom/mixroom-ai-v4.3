import base64
import copy
import hashlib
import re
import threading
import unittest
from io import BytesIO
from types import SimpleNamespace
from unittest import mock

import support  # noqa: F401
from src.common import collaboration_repository as repository_module
from src.common import cloud_project_upload_sessions as sessions_module
from src.common.collaboration_repository import CollaborationRepository
from test_cloud_project_permissions import ConditionalTable, group_record, project_record


def error(code):
    return repository_module.ClientError({"Error": {"Code": code}}, "Test")


class SessionTable(ConditionalTable):
    """Atomic test store; real expression checks live in the Local suite."""
    def __init__(self, *records):
        super().__init__(*records)
        self.lock = threading.RLock()
        self.before_write = None
        self.put_item = mock.Mock(side_effect=self._put)
        self.delete_item = mock.Mock(side_effect=self._delete)
        self.scan = mock.Mock(side_effect=lambda **_: {"Items": copy.deepcopy(list(self.items.values()))})

    def _condition_matches(self, operation, current):
        for clause in operation.get("ConditionExpression", "").split(" AND "):
            greater = re.fullmatch(r"([#\w]+) (>|<=) (:\w+)", clause)
            if greater:
                field = operation["ExpressionAttributeNames"][greater[1]]
                value = operation["ExpressionAttributeValues"][greater[3]]
                if field not in current or not (current[field] > value if greater[2] == ">" else current[field] <= value):
                    return False
            elif not super()._condition_matches({**operation, "ConditionExpression": clause}, current):
                return False
        return True

    def transact_write_items(self, **args):
        with self.lock:
            self._write_hook()
            return super().transact_write_items(**args)

    def get_item(self, **args):
        with self.lock:
            return super().get_item(**args)

    def _write_hook(self):
        if self.before_write:
            hook, self.before_write = self.before_write, None
            hook()

    def _put(self, **args):
        with self.lock:
            self._write_hook()
            item = args["Item"]
            if not self._condition_matches(args, self.items.get(item["entity_id"], {})):
                raise error("ConditionalCheckFailedException")
            self.items[item["entity_id"]] = copy.deepcopy(item)

    def _delete(self, **args):
        with self.lock:
            self._write_hook()
            entity_id = args["Key"]["entity_id"]
            if not self._condition_matches(args, self.items.get(entity_id, {})):
                raise error("ConditionalCheckFailedException")
            self.items.pop(entity_id, None)


class ObjectStore:
    """Provider contract fake: checksum PUTs, opaque ETags, conditional copies."""
    def __init__(self):
        self.objects = {}
        self.meta = SimpleNamespace(endpoint_url="https://objects.example")
        self.urls = {}
        self.before_copy = None
        self.before_head = None
        self.generate_presigned_url = mock.Mock(side_effect=self._sign)
        self.head_object = mock.Mock(side_effect=self._head)
        self.copy_object = mock.Mock(side_effect=self._copy)
        self.delete_object = mock.Mock(side_effect=self._delete)
        self.put_object = mock.Mock(return_value={})

    def _sign(self, operation, *, Params, ExpiresIn):
        url = f"https://objects.example/{len(self.urls)}"
        self.urls[url] = copy.deepcopy(Params)
        return url

    def upload(self, url, body):
        params = self.urls[url]
        if params.get("ContentMD5") != base64.b64encode(hashlib.md5(body).digest()).decode():
            raise error("BadDigest")
        self.objects[(params["Bucket"], params["Key"])] = body

    def _head(self, *, Bucket, Key):
        if self.before_head:
            hook, self.before_head = self.before_head, None
            hook()
        body = self.objects.get((Bucket, Key))
        if body is None:
            raise error("NoSuchKey")
        return {"ContentLength": len(body), "ETag": '"opaque-' + hashlib.sha256(body).hexdigest() + '"'}

    def _copy(self, *, Bucket, Key, CopySource, **args):
        if self.before_copy:
            hook, self.before_copy = self.before_copy, None
            hook()
        source = self._head(Bucket=CopySource["Bucket"], Key=CopySource["Key"])
        if "CopySourceIfMatch" in args and args["CopySourceIfMatch"] != source["ETag"]:
            raise error("PreconditionFailed")
        self.objects[(Bucket, Key)] = self.objects[(CopySource["Bucket"], CopySource["Key"])]
        return {"CopyObjectResult": {"ETag": source["ETag"]}, "VersionId": "v-copy"}

    def _delete(self, *, Bucket, Key):
        self.objects.pop((Bucket, Key), None)


class UploadFixture(unittest.TestCase):
    def setUp(self):
        self.repository = CollaborationRepository.__new__(CollaborationRepository)
        self.table = SessionTable(project_record())
        self.repository._table = self.table
        self.repository._personal_cloud_quota_entitlement = lambda _: {
            "capabilities": {"cloud_projects": True},
            "limits": {"storage_gb": "custom", "cloud_projects": "custom"},
        }
        self.repository.reconcile_cloud_project_owner_quota("owner")
        self.table.transactions.clear()
        self.objects = ObjectStore()
        self.repository._object_client = lambda: self.objects
        self.repository.list_memberships = lambda **_: []
        self.repository._list_by_index = lambda _, field, value: [
            copy.deepcopy(item) for item in self.table.items.values() if item.get(field) == value
        ]
        self.clock = 1_000_000
        self.body = b"a complete mixroom bundle"
        self.payload = {
            "project_id": "cp-1", "operation_id": "save-1", "expected_revision": 4,
            "name": "Second mix", "size_bytes": len(self.body),
            "content_md5": base64.b64encode(hashlib.md5(self.body).digest()).decode(),
        }
        for patch in (
            mock.patch.object(repository_module.config, "CLOUD_PROJECT_DOCUMENTS_BUCKET", "projects"),
            mock.patch.object(repository_module.config, "CLOUD_PROJECT_STORAGE_PROVIDER", "s3"),
            mock.patch.object(repository_module.config, "CLOUD_PROJECT_R2_ENDPOINT_URL", "https://objects.example"),
            mock.patch.object(sessions_module.time, "time", side_effect=lambda: self.clock),
        ):
            patch.start()
            self.addCleanup(patch.stop)

    def initialize(self, **changes):
        return self.repository.initialize_cloud_project_upload_session("owner", {**self.payload, **changes})

    def upload(self, **changes):
        response = self.initialize(**changes)
        self.objects.upload(response["upload_url"], self.body)
        return response

    def complete(self, operation="save-1"):
        return self.repository.complete_cloud_project_upload_session("owner", operation)

    def session(self, operation="save-1"):
        return self.table.items[sessions_module.CloudProjectUploadSessions._session_id("owner", operation)]

    def project(self):
        return self.table.items["cloud_project#cp-1"]


class CloudProjectUploadSessionTests(UploadFixture):
    def test_initialization_is_independent_idempotent_and_internal(self):
        first = self.initialize()
        again = self.initialize()
        second = self.initialize(operation_id="save-2")
        self.assertEqual(self.objects.urls[first["upload_url"]], self.objects.urls[again["upload_url"]])
        self.assertNotEqual(self.session()["staging_key"], self.session("save-2")["staging_key"])
        self.assertNotIn("group_id", self.project())
        self.assertNotIn("pending_upload_key", self.project())
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["status"], "preparing")
        self.assertEqual(first["base_revision"], second["base_revision"])
        self.assertEqual(self.repository.cloud_project_storage_usage("owner"), {"project_count": 1, "used_bytes": 128})
        self.assertTrue(all(read["ConsistentRead"] for read in self.table.reads))
        for changes in ({"name": "changed"}, {"expected_revision": 5}, {"size_bytes": 1}, {"project_id": "other"}):
            with self.subTest(changes=changes), self.assertRaisesRegex(ValueError, "operation ID conflict"):
                self.initialize(**changes)

    def test_input_validation(self):
        for changes in (
            {"operation_id": ""}, {"expected_revision": None}, {"expected_revision": True},
            {"expected_revision": 4.5}, {"size_bytes": 0}, {"size_bytes": True},
            {"size_bytes": sessions_module.MAX_COPY_BYTES + 1}, {"name": ""},
            {"content_md5": "wrong"}, {"content_md5": base64.b64encode(b"short").decode()},
        ):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.initialize(**changes)
        self.assertEqual(len(self.table.items), 2)  # Source and prepared accounting.

    def test_wrong_owner_scope_and_variant_rejected(self):
        with self.assertRaises(FileNotFoundError):
            self.repository.initialize_cloud_project_upload_session("other", self.payload)
        for changes in ({"workspace_id": "ws"}, {"organization_id": "org"}, {"member_kind": "frozen"}):
            original = project_record(**changes)
            self.table.items = {original["entity_id"]: original}
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.initialize()
        self.table.items = {"cloud_project#cp-1": project_record(group_id="cp-1"),
                            "cloud_project_group#cp-1": group_record()}
        for role in ("editor", "viewer"):
            self.repository.set_cloud_project_group_grant("owner", "cp-1", "other", role)
            with self.assertRaises(FileNotFoundError):
                self.repository.initialize_cloud_project_upload_session("other", self.payload)

    def test_rejects_stale_base_and_pending_legacy_upload(self):
        with self.assertRaisesRegex(ValueError, "revision conflict"):
            self.initialize(expected_revision=3)
        self.project()["pending_upload_key"] = "pending-uploads/legacy.mixroom"
        with self.assertRaisesRegex(ValueError, "legacy cloud upload"):
            self.initialize()

    def test_s3_and_r2_signed_headers_and_conditional_copy(self):
        for provider in ("s3", "r2"):
            with self.subTest(provider=provider), mock.patch.object(repository_module.config, "CLOUD_PROJECT_STORAGE_PROVIDER", provider):
                response = self.upload(operation_id=provider, expected_revision=int(self.project()["document_revision"]))
                signed = self.objects.urls[response["upload_url"]]
                self.assertEqual(signed["ContentMD5"], self.payload["content_md5"])
                self.assertEqual(response["upload_headers"]["content-md5"], self.payload["content_md5"])
                self.assertEqual("ServerSideEncryption" in signed, provider == "s3")
                self.assertLessEqual(self.objects.generate_presigned_url.call_args.kwargs["ExpiresIn"], 900)
                result = self.complete(provider)
                args = self.objects.copy_object.call_args.kwargs
                self.assertIn("CopySourceIfMatch", args)
                self.assertEqual("ServerSideEncryption" in args, provider == "s3")
                self.assertFalse(result["document_key"].startswith("pending-uploads/"))
                self.assertNotIn(result["document_key"], [p["Key"] for p in self.objects.urls.values()])

    def test_publish_is_atomic_and_completed_result_is_stable(self):
        self.upload()
        result = self.complete()
        self.assertEqual(result["document_revision"], 5)
        self.assertEqual(self.project()["group_id"], "cp-1")
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["name"], "Second mix")
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["access_version"], 0)
        self.assertEqual(self.table.items["cloud_project_group#cp-1"]["status"], "preparing")
        self.upload(operation_id="save-2", expected_revision=5, name="Third mix")
        latest = self.complete("save-2")
        self.assertEqual(latest["document_revision"], 6)
        self.assertEqual(self.complete(), result)
        self.assertEqual(self.initialize(), {"status": "completed", "result": result})
        self.assertEqual(self.repository.abort_cloud_project_upload_session("owner", "save-1"),
                         {"status": "completed", "result": result})

    def test_two_saves_same_base_only_one_can_publish(self):
        self.upload()
        self.upload(operation_id="save-2")
        winner = self.complete()
        with self.assertRaisesRegex(ValueError, "revision conflict"):
            self.complete("save-2")
        self.assertEqual(self.project()["document_key"], winner["document_key"])
        self.assertEqual(self.session("save-2")["status"], "conflicted")
        self.assertEqual(len(self.objects.objects), 1)  # conflicting session closed and staging removed

    def test_concurrent_completion_uses_unique_candidates_and_cleans_only_loser(self):
        self.upload()
        winning = []
        self.table.before_transaction = lambda: winning.append(self.complete())
        result = self.complete()
        self.assertEqual(result, winning[0])
        keys = [call.kwargs["Key"] for call in self.objects.copy_object.call_args_list]
        self.assertEqual(len(keys), 2)
        self.assertEqual(len(set(keys)), 2)
        self.assertEqual(list(self.objects.objects), [("projects", result["document_key"])])

    def test_completion_recovers_when_other_request_removed_staging(self):
        self.upload()
        winning = []
        self.objects.before_head = lambda: winning.append(self.complete())
        self.assertEqual(self.complete(), winning[0])

    def test_successful_commit_with_lost_response_recovers(self):
        self.upload()
        original = self.table.transact_write_items
        def lost_response(**args):
            original(**args)
            raise error("InternalServerError")
        self.table.transact_write_items = lost_response
        result = self.complete()
        self.assertEqual(result["document_revision"], 5)
        self.assertEqual(self.complete(), result)
        self.assertIn(("projects", result["document_key"]), self.objects.objects)

    def test_uncertain_database_outcome_keeps_candidate(self):
        self.upload()
        self.table.transact_write_items = mock.Mock(side_effect=error("InternalServerError"))
        with self.assertRaises(repository_module.ClientError):
            self.complete()
        candidate = self.objects.copy_object.call_args.kwargs["Key"]
        self.assertIn(("projects", candidate), self.objects.objects)
        self.assertEqual(self.project()["document_revision"], 4)
        self.assertEqual(self.session()["status"], "pending")
        self.assertEqual(self.objects.delete_object.call_count, 0)

    def test_complete_racing_abort_cannot_publish(self):
        self.upload()
        self.table.before_transaction = lambda: self.repository.abort_cloud_project_upload_session("owner", "save-1")
        with self.assertRaisesRegex(ValueError, "aborted"):
            self.complete()
        self.assertEqual(self.project()["document_revision"], 4)
        self.assertEqual(self.objects.objects, {})

    def test_abort_racing_completed_publication_returns_success(self):
        self.upload()
        results = []
        self.table.before_write = lambda: results.append(self.complete())
        aborted = self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.assertEqual(aborted, {"status": "completed", "result": results[0]})
        self.assertIn(("projects", results[0]["document_key"]), self.objects.objects)

    def test_expiry_before_and_during_completion(self):
        self.upload()
        self.clock += sessions_module.SESSION_SECONDS
        with self.assertRaisesRegex(ValueError, "expired"):
            self.complete()
        self.assertEqual(self.session()["status"], "expired")
        self.assertEqual(self.objects.copy_object.call_count, 0)
        self.upload(operation_id="save-2")
        self.objects.before_copy = lambda: setattr(self, "clock", self.clock + sessions_module.SESSION_SECONDS)
        with self.assertRaisesRegex(ValueError, "expired"):
            self.complete("save-2")
        self.assertEqual(self.project()["document_revision"], 4)
        self.assertEqual(self.session("save-2")["status"], "expired")

    def test_expiry_retry_and_abort_are_terminal(self):
        self.initialize()
        self.clock += sessions_module.SESSION_SECONDS - 10
        self.initialize()
        self.assertEqual(self.objects.generate_presigned_url.call_args.kwargs["ExpiresIn"], 10)
        self.clock += 10
        with self.assertRaisesRegex(ValueError, "expired"):
            self.initialize()
        self.assertEqual(self.session()["status"], "expired")
        self.initialize(operation_id="save-2")
        self.assertEqual(self.repository.abort_cloud_project_upload_session("owner", "save-2"), {"status": "aborted"})
        with self.assertRaisesRegex(ValueError, "aborted"):
            self.initialize(operation_id="save-2")

    def test_source_and_group_changes_at_commit_roll_back_everything(self):
        mutations = (
            lambda: self.project().update(document_revision=5),
            lambda: self.project().update(user_id="other"),
            lambda: self.project().update(name="Changed without revision"),
            lambda: self.project().update(workspace_id="ws"),
            lambda: self.project().update(pending_upload_key="legacy-key"),
            lambda: self.table.items.pop("cloud_project#cp-1"),
            lambda: self.table.items.pop("cloud_project_group#cp-1"),
            lambda: self.table.items["cloud_project_group#cp-1"].update(status="deleted"),
            lambda: self.table.items["cloud_project_group#cp-1"].update(access_version=1),
            lambda: self.table.items["cloud_project_group#cp-1"].update(owner_user_id="other"),
        )
        for mutate in mutations:
            with self.subTest(mutation=mutate):
                self.table.items = {"cloud_project#cp-1": project_record()}
                self.repository.reconcile_cloud_project_owner_quota("owner")
                self.objects.objects.clear()
                self.upload()
                self.table.before_transaction = mutate
                with self.assertRaises(ValueError):
                    self.complete()
                self.assertEqual(self.session()["status"], "conflicted")
                self.assertNotIn("group_id", self.table.items.get("cloud_project#cp-1", {}))
                candidate = self.objects.copy_object.call_args.kwargs["Key"]
                self.assertNotIn(("projects", candidate), self.objects.objects)

    def test_missing_upload_wrong_size_and_checksum_do_not_publish(self):
        response = self.initialize()
        with self.assertRaises(FileNotFoundError):
            self.complete()
        with self.assertRaises(repository_module.ClientError):
            self.objects.upload(response["upload_url"], b"wrong checksum")
        self.objects.upload(response["upload_url"], self.body)
        self.session()["size_bytes"] += 1
        with self.assertRaisesRegex(ValueError, "size"):
            self.complete()
        self.assertNotIn("group_id", self.project())

    def test_changed_staging_and_failed_copy_do_not_publish(self):
        self.upload()
        self.objects.before_copy = lambda: self.objects.objects.update({("projects", self.session()["staging_key"]): b"changed"})
        with self.assertRaises(repository_module.ClientError):
            self.complete()
        self.assertNotIn("group_id", self.project())
        self.objects.objects[("projects", self.session()["staging_key"])] = self.body
        self.objects.copy_object.side_effect = error("ServiceUnavailable")
        with self.assertRaises(repository_module.ClientError):
            self.complete()
        self.assertEqual(self.session()["status"], "pending")

    def test_final_object_verification_failure_does_not_publish(self):
        self.upload()
        original = self.objects._head
        def wrong_size(**args):
            value = original(**args)
            if args["Key"].startswith("cloud-project-groups/"):
                value["ContentLength"] += 1
            return value
        self.objects.head_object.side_effect = wrong_size
        with self.assertRaisesRegex(ValueError, "verification"):
            self.complete()
        candidate = self.objects.copy_object.call_args.kwargs["Key"]
        self.assertNotIn(("projects", candidate), self.objects.objects)

    def test_config_changes_reject_publication_without_object_access(self):
        self.upload()
        for field, value in (("CLOUD_PROJECT_STORAGE_PROVIDER", "r2"), ("CLOUD_PROJECT_DOCUMENTS_BUCKET", "elsewhere")):
            with mock.patch.object(repository_module.config, field, value), self.assertRaisesRegex(ValueError, "configuration changed"):
                self.complete()
        self.assertEqual(self.objects.head_object.call_count, 0)
        self.assertEqual(self.project()["document_revision"], 4)

    def test_storage_config_change_during_copy_cannot_publish(self):
        self.upload()
        patch = mock.patch.object(repository_module.config, "CLOUD_PROJECT_DOCUMENTS_BUCKET", "elsewhere")
        self.addCleanup(patch.stop)
        self.objects.before_copy = patch.start
        with self.assertRaisesRegex(ValueError, "configuration changed"):
            self.complete()
        self.assertEqual(self.session()["status"], "pending")
        self.assertNotIn("group_id", self.project())

    def test_missing_legacy_revision_uses_zero_and_preserves_empty_scope(self):
        del self.project()["document_revision"]
        self.project().update(workspace_id="", organization_id="")
        self.upload(expected_revision=0)
        result = self.complete()
        self.assertEqual(result["document_revision"], 1)
        self.assertEqual(result["workspace_id"], "")
        self.assertEqual(result["organization_id"], "")

    def test_malformed_stored_revision_cannot_be_truncated(self):
        for value in (4.5, True, "4", None, -1):
            with self.subTest(value=value):
                self.table.items = {"cloud_project#cp-1": project_record(document_revision=value)}
                with self.assertRaisesRegex(ValueError, "revision is invalid"):
                    self.initialize()
                self.assertNotIn("group_id", self.project())

    def test_legacy_upload_started_after_session_remains_supported_and_blocks_session(self):
        self.upload()
        legacy = self.repository.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": len(self.body)})
        with self.assertRaisesRegex(ValueError, "revision conflict"):
            self.complete()
        self.objects.objects[("projects", legacy["pending_upload_key"])] = self.body
        result = self.repository.complete_personal_cloud_project_upload("owner", "cp-1")
        self.assertEqual(result["document_revision"], 5)
        self.assertNotIn("group_id", result)
        self.assertEqual(self.session()["status"], "conflicted")

    def test_r2_endpoint_change_is_detected(self):
        with mock.patch.object(repository_module.config, "CLOUD_PROJECT_STORAGE_PROVIDER", "r2"), \
                mock.patch.object(repository_module.config, "CLOUD_PROJECT_R2_ENDPOINT_URL", "https://objects.example"):
            self.upload()
            with mock.patch.object(repository_module.config, "CLOUD_PROJECT_R2_ENDPOINT_URL", "https://different.example"), \
                    self.assertRaisesRegex(ValueError, "configuration changed"):
                self.complete()

    def test_r2_secret_endpoint_override_cannot_issue_upload_url(self):
        with mock.patch.object(repository_module.config, "CLOUD_PROJECT_STORAGE_PROVIDER", "r2"), \
                mock.patch.object(repository_module.config, "CLOUD_PROJECT_R2_ENDPOINT_URL", "https://objects.example"):
            self.objects.meta.endpoint_url = "https://another-account.example"
            with self.assertRaisesRegex(ValueError, "configuration changed"):
                self.initialize()
            self.objects.generate_presigned_url.assert_not_called()
            self.assertNotIn(sessions_module.CloudProjectUploadSessions._session_id("owner", "save-1"), self.table.items)

    def test_r2_secret_endpoint_change_blocks_publication_and_abort_cleanup(self):
        with mock.patch.object(repository_module.config, "CLOUD_PROJECT_STORAGE_PROVIDER", "r2"), \
                mock.patch.object(repository_module.config, "CLOUD_PROJECT_R2_ENDPOINT_URL", "https://objects.example"):
            self.payload["size_bytes"] = 180
            self.body = b"x" * 180
            self.payload["content_md5"] = base64.b64encode(hashlib.md5(self.body).digest()).decode()
            self.upload()
            source = copy.deepcopy(self.project())
            self.objects.meta.endpoint_url = "https://another-account.example"
            with self.assertRaisesRegex(ValueError, "configuration changed"):
                self.complete()
            self.objects.head_object.assert_not_called()
            self.objects.copy_object.assert_not_called()
            self.assertEqual(self.project(), source)
            self.assertEqual(self.repository.abort_cloud_project_upload_session("owner", "save-1")["status"], "aborted")
            self.objects.delete_object.assert_not_called()
            quota = self.repository._cloud_quota()
            self.assertEqual(self.table.items[quota.key("owner")]["reserved_bytes"], 0)

    def test_r2_routing_change_after_copy_retains_candidate_and_allows_safe_retry(self):
        with mock.patch.object(repository_module.config, "CLOUD_PROJECT_STORAGE_PROVIDER", "r2"):
            self.upload()
            source = copy.deepcopy(self.project())
            self.objects.before_copy = lambda: setattr(self.objects.meta, "endpoint_url", "https://another-account.example")
            with self.assertRaisesRegex(ValueError, "configuration changed"):
                self.complete()
            self.assertEqual(self.project(), source)
            self.assertEqual(self.session()["status"], "pending")
            candidate_keys = {key for _, key in self.objects.objects if key.startswith("cloud-project-groups/")}
            self.assertEqual(len(candidate_keys), 1)
            self.objects.meta.endpoint_url = "https://objects.example"
            result = self.complete()
            self.assertNotIn(result["document_key"], candidate_keys)
            self.assertEqual(result["document_revision"], 5)
            self.assertEqual(self.complete(), result)

    def test_r2_shared_upload_requires_explicit_route_even_with_secret_credentials(self):
        with mock.patch.object(repository_module.config, "CLOUD_PROJECT_STORAGE_PROVIDER", "r2"), \
                mock.patch.object(repository_module.config, "CLOUD_PROJECT_R2_ENDPOINT_URL", ""), \
                mock.patch.object(repository_module.config, "CLOUD_PROJECT_R2_ACCOUNT_ID", ""):
            with self.assertRaisesRegex(ValueError, "configuration changed"):
                self.initialize()
            self.objects.generate_presigned_url.assert_not_called()

    def test_reused_upload_url_never_alters_published_bytes(self):
        response = self.upload()
        result = self.complete()
        self.objects.upload(response["upload_url"], self.body)
        with self.assertRaises(repository_module.ClientError):
            self.objects.upload(response["upload_url"], b"changed")
        self.assertEqual(self.objects.objects[("projects", result["document_key"])], self.body)
        self.assertEqual(self.complete(), result)

    def test_completed_retry_retains_receipt_without_authorizing_deleted_source(self):
        self.upload()
        result = self.complete()
        self.table.items.pop("cloud_project#cp-1")
        self.assertEqual(self.complete(), result)
        from src.common.cloud_project_downloads import CloudProjectDownloads, DownloadError
        with self.assertRaises(DownloadError) as denied:
            CloudProjectDownloads(self.repository).initialize("owner", "cp-1", "cp-1")
        self.assertEqual(denied.exception.code, "PROJECT_NOT_FOUND")

    def test_database_read_failures_propagate(self):
        self.table.get_item = mock.Mock(side_effect=error("InternalServerError"))
        for call in (lambda: self.initialize(), lambda: self.complete(),
                     lambda: self.repository.abort_cloud_project_upload_session("owner", "save-1")):
            with self.assertRaises(repository_module.ClientError):
                call()
        self.assertEqual(self.objects.generate_presigned_url.call_count, 0)

    def test_initialization_lost_response_and_concurrent_retry(self):
        self.repository.ensure_cloud_project_group("owner", "cp-1")
        original = self.table.transact_write_items
        def lost_response(**args):
            original(**args)
            raise error("InternalServerError")
        self.table.transact_write_items = lost_response
        with self.assertRaises(repository_module.ClientError):
            self.initialize()
        self.table.transact_write_items = original
        retry = self.initialize()
        self.assertEqual(retry["status"], "pending")
        self.assertEqual(len([i for i in self.table.items.values() if i.get("entity_type") == "cloud_project_upload"]), 1)
        concurrent = []
        self.table.before_transaction = lambda: concurrent.append(self.initialize(operation_id="save-2"))
        result = self.initialize(operation_id="save-2")
        self.assertEqual(self.objects.urls[result["upload_url"]], self.objects.urls[concurrent[0]["upload_url"]])

    def test_expiry_racing_success_cannot_expire_completed_session(self):
        self.upload()
        session = copy.deepcopy(self.session())
        result = self.complete()
        self.clock += sessions_module.SESSION_SECONDS
        closed = sessions_module.CloudProjectUploadSessions(self.repository)._close(session, "expired")
        self.assertEqual(closed["status"], "completed")
        self.assertEqual(closed["result"], result)
        self.assertIn(("projects", result["document_key"]), self.objects.objects)

    def test_abort_after_source_deletion_only_closes_callers_session(self):
        self.upload()
        self.table.items.pop("cloud_project#cp-1")
        with self.assertRaises(FileNotFoundError):
            self.repository.abort_cloud_project_upload_session("other", "save-1")
        self.assertEqual(self.repository.abort_cloud_project_upload_session("owner", "save-1"), {"status": "aborted"})
        self.assertEqual(self.objects.objects, {})

    def test_stale_unmarked_index_row_is_reauthorized(self):
        stale = copy.deepcopy(self.project())
        self.upload()
        winner = self.complete()
        self.repository.list_owned_cloud_projects = lambda _: [stale]
        listed = self.repository.build_user_access_snapshot("owner")["cloud_projects"]
        self.assertEqual(len(listed), 1)
        self.assertEqual(listed[0]["project_id"], "cp-1")
        self.assertEqual(listed[0]["document_key"], winner["document_key"])
        self.assertFalse(listed[0]["can_write"])
        self.table.items.pop("cloud_project#cp-1")
        self.assertEqual(self.repository.build_user_access_snapshot("owner")["cloud_projects"], [])

    def test_legacy_personal_draft_remains_visible_after_authoritative_read(self):
        self.project()["status"] = "draft"
        snapshot = self.repository.build_user_access_snapshot("owner")
        self.assertEqual(len(snapshot["cloud_projects"]), 1)
        self.assertEqual(snapshot["cloud_projects"][0]["status"], "draft")
        self.assertTrue(snapshot["cloud_projects"][0]["can_write"])


class LegacyCloudPublicationGuardTests(UploadFixture):
    def test_late_bundle_copy_cannot_change_newer_published_bytes(self):
        pending = self.repository.create_cloud_project_upload("owner", {
            "project_id": "cp-1", "size_bytes": len(self.body),
        })
        self.objects.objects[("projects", pending["pending_upload_key"])] = self.body
        winner_body, winner = b"newer published bundle", []
        def delayed_copy(**args):
            captured = self.objects.objects[(args["CopySource"]["Bucket"], args["CopySource"]["Key"])]
            if captured == self.body:
                newer = self.repository.create_cloud_project_upload("owner", {
                    "project_id": "cp-1", "size_bytes": len(winner_body),
                })
                self.objects.objects[("projects", newer["pending_upload_key"])] = winner_body
                winner.append(self.repository.complete_personal_cloud_project_upload("owner", "cp-1"))
            self.objects.objects[(args["Bucket"], args["Key"])] = captured
            return {"VersionId": "winning" if captured == winner_body else "losing"}
        self.objects.copy_object.side_effect = delayed_copy
        with self.assertRaisesRegex(ValueError, "revision conflict"):
            self.repository.complete_personal_cloud_project_upload("owner", "cp-1")
        self.assertEqual(self.project()["document_revision"], 5)
        self.assertEqual(self.project()["document_key"], winner[0]["document_key"])
        self.assertEqual(self.objects.objects[("projects", self.project()["document_key"])], winner_body)
        self.assertNotEqual(self.objects.copy_object.call_args_list[0].kwargs["Key"],
                            self.objects.copy_object.call_args_list[1].kwargs["Key"])

    def test_late_json_and_admin_writes_cannot_change_newer_published_document(self):
        for admin in (False, True):
            with self.subTest(admin=admin):
                self.table.items["cloud_project#cp-1"] = project_record(storage_mode="s3_json")
                self.repository.reconcile_cloud_project_owner_quota("owner")
                self.repository.get_workspace = lambda _: {"organization_id": "org"}
                winner = []
                def delayed_put(**args):
                    if args["Body"] == b'{"tempo":120}':
                        winner.append(self.repository.update_user_cloud_project("owner", "cp-1", {
                            "expected_revision": 4, "document": {"tempo": 126},
                        }))
                    self.objects.objects[(args["Bucket"], args["Key"])] = args["Body"]
                    return {}
                self.objects.put_object.side_effect = delayed_put
                self.objects.get_object = mock.Mock(side_effect=lambda **args: {
                    "Body": BytesIO(self.objects.objects[(args["Bucket"], args["Key"])])})
                with self.assertRaisesRegex(ValueError, "revision conflict"):
                    if admin:
                        self.repository.save_cloud_project({"workspace_id": "ws", "project_id": "cp-1", "document": {"tempo": 120}})
                    else:
                        self.repository.update_user_cloud_project("owner", "cp-1", {"expected_revision": 4, "document": {"tempo": 120}})
                self.assertEqual(self.project()["document_key"], winner[0]["document_key"])
                self.assertEqual(self.repository.get_user_cloud_project("owner", "cp-1")["document"], {"tempo": 126})

    def test_legacy_reads_pin_preexisting_s3_versions_but_omit_them_for_r2(self):
        self.project()["document_version_id"] = "published-version"
        self.objects.get_object = mock.Mock(return_value={"Body": BytesIO(b'{}')})
        for supports_versions in (True, False):
            with self.subTest(supports_versions=supports_versions), mock.patch.object(repository_module,
                    "supports_object_versions", return_value=supports_versions):
                self.repository.get_cloud_project_download_url("owner", "cp-1")
                self.repository._load_project_document(self.project())
                for params in (self.objects.generate_presigned_url.call_args.kwargs["Params"],
                        self.objects.get_object.call_args.kwargs):
                    self.assertEqual(params.get("VersionId"), "published-version" if supports_versions else None)

    def configure_purge(self, candidate):
        self.repository.get_organization = lambda _: {"organization_id": "org-1"}
        self.table.items["workspace#ws-1"] = {
            "entity_id": "workspace#ws-1", "entity_type": "workspace",
            "workspace_id": "ws-1", "organization_id": "org-1",
        }
        self.repository.list_cloud_projects = lambda **_: [copy.deepcopy(candidate)]
        self.repository.transition_organization_lifecycle = mock.Mock(return_value={"status": "purged"})

    def test_organization_purge_skips_stale_workspace_candidate_now_in_personal_group(self):
        stale = project_record(workspace_id="ws-1", organization_id="org-1")
        self.configure_purge(stale)
        self.project().update(group_id="cp-1", document_key="published/winner.mixroom")
        self.repository.purge_organization_cloud_storage("org-1")
        self.assertEqual(self.project()["group_id"], "cp-1")
        self.table.delete_item.assert_not_called()
        self.objects.delete_object.assert_not_called()

    def test_organization_purge_racing_scope_change_and_attachment_cannot_delete_source(self):
        self.project().update(workspace_id="ws-1", organization_id="org-1")
        self.configure_purge(self.project())
        def attach_personal_group():
            self.project().pop("workspace_id")
            self.project().pop("organization_id")
            self.project().update(group_id="cp-1", document_key="published/winner.mixroom", document_revision=5)
        self.table.before_write = attach_personal_group
        with self.assertRaisesRegex(PermissionError, "Update Mixroom"):
            self.repository.purge_organization_cloud_storage("org-1")
        self.assertEqual(self.project()["document_key"], "published/winner.mixroom")
        self.objects.delete_object.assert_not_called()
        self.repository.transition_organization_lifecycle.assert_not_called()

    def test_organization_purge_keeps_legacy_workspace_behavior(self):
        # Older workspace records can inherit organization identity from workspace.
        self.project().update(workspace_id="ws-1", pending_upload_key="pending-uploads/legacy.mixroom")
        self.configure_purge(self.project())
        with mock.patch.object(repository_module, "supports_object_versions", return_value=False):
            result = self.repository.purge_organization_cloud_storage("org-1")
        self.assertEqual(result, {"status": "purged"})
        self.assertNotIn("cloud_project#cp-1", self.table.items)
        self.assertEqual({call.kwargs["Key"] for call in self.objects.delete_object.call_args_list},
                         {"users/owner/projects/cp-1/latest.mixroom", "pending-uploads/legacy.mixroom"})
        self.repository.transition_organization_lifecycle.assert_called_once()

    def test_organization_purge_scope_read_failure_does_not_acknowledge_success(self):
        self.project().update(workspace_id="ws-1", organization_id="org-1")
        self.configure_purge(self.project())
        original = self.table.get_item
        def read(**args):
            if args["Key"]["entity_id"] == "workspace#ws-1":
                raise error("InternalServerError")
            return original(**args)
        self.table.get_item = mock.Mock(side_effect=read)
        with self.assertRaises(repository_module.ClientError):
            self.repository.purge_organization_cloud_storage("org-1")
        self.assertIn("cloud_project#cp-1", self.table.items)
        self.objects.delete_object.assert_not_called()
        self.repository.transition_organization_lifecycle.assert_not_called()

    def test_each_legacy_mutation_loses_to_group_attachment(self):
        for operation in ("initialize", "complete", "abort", "json", "admin", "delete"):
            with self.subTest(operation=operation):
                source = project_record(pending_upload=True, pending_upload_key="pending-uploads/legacy.mixroom",
                    pending_upload_size_bytes=len(self.body), pending_upload_name="Old save",
                    target_document_key="users/owner/projects/cp-1/latest.mixroom")
                self.table.items = {source["entity_id"]: source, "workspace#ws": {
                    "entity_id": "workspace#ws", "entity_type": "workspace", "workspace_id": "ws", "organization_id": "org"}}
                self.objects.objects = {("projects", source["pending_upload_key"]): self.body,
                                        ("projects", "published/winner.mixroom"): b"newest"}
                self.objects.delete_object.reset_mock()
                def attach():
                    self.project().update(group_id="cp-1", document_key="published/winner.mixroom", document_revision=5)
                self.table.before_write = attach
                self.repository.get_workspace = lambda _: {"workspace_id": "ws", "organization_id": "org"}
                calls = {
                    "initialize": lambda: self.repository.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": len(self.body)}),
                    "complete": lambda: self.repository.complete_personal_cloud_project_upload("owner", "cp-1"),
                    "abort": lambda: self.repository.abort_personal_cloud_project_upload("owner", "cp-1"),
                    "json": lambda: self.repository.update_user_cloud_project("owner", "cp-1", {"document": {}, "expected_revision": 4}),
                    "admin": lambda: self.repository.save_cloud_project({"workspace_id": "ws", "project_id": "cp-1", "document": {}}),
                    "delete": lambda: self.repository.delete_personal_cloud_project("owner", "cp-1"),
                }
                with self.assertRaisesRegex(PermissionError, "Update Mixroom") as failure:
                    calls[operation]()
                self.assertNotIn("belongs to another account", str(failure.exception))
                self.assertEqual(self.project()["document_key"], "published/winner.mixroom")
                self.assertEqual(self.project()["group_id"], "cp-1")
                self.objects.delete_object.assert_not_called()
                self.assertIn(("projects", "published/winner.mixroom"), self.objects.objects)

    def test_legacy_new_record_cannot_replace_concurrent_existing_record(self):
        self.table.items.clear()
        self.table.before_write = lambda: self.table.items.update({"cloud_project#cp-1": project_record()})
        with self.assertRaisesRegex(ValueError, "revision conflict"):
            self.repository.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": len(self.body)})
        self.assertEqual(self.project()["document_revision"], 4)
        self.assertNotIn("pending_upload_key", self.project())
        self.assertEqual(self.objects.generate_presigned_url.call_count, 0)

    def test_legacy_pending_replacement_never_deletes_until_write_succeeds(self):
        self.project().update(pending_upload_key="pending-uploads/old.mixroom")
        self.table.before_write = lambda: self.project().update(document_revision=5)
        with self.assertRaisesRegex(ValueError, "revision conflict"):
            self.repository.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": len(self.body)})
        self.objects.delete_object.assert_not_called()

    def test_legacy_delete_and_abort_never_recreate_deleted_record(self):
        for operation in ("complete", "abort", "json", "admin"):
            with self.subTest(operation=operation):
                source = project_record(pending_upload_key="pending-uploads/legacy.mixroom",
                    pending_upload_size_bytes=len(self.body), target_document_key="latest.mixroom")
                self.table.items = {source["entity_id"]: source, "workspace#ws": {
                    "entity_id": "workspace#ws", "entity_type": "workspace", "workspace_id": "ws", "organization_id": "org"}}
                self.objects.objects[("projects", source["pending_upload_key"])] = self.body
                self.table.before_write = lambda: self.table.items.pop(source["entity_id"])
                self.repository.get_workspace = lambda _: {"organization_id": "org"}
                calls = {
                    "complete": lambda: self.repository.complete_personal_cloud_project_upload("owner", "cp-1"),
                    "abort": lambda: self.repository.abort_personal_cloud_project_upload("owner", "cp-1"),
                    "json": lambda: self.repository.update_user_cloud_project("owner", "cp-1", {"document": {}, "expected_revision": 4}),
                    "admin": lambda: self.repository.save_cloud_project({"workspace_id": "ws", "project_id": "cp-1"}),
                }
                with self.assertRaisesRegex(ValueError, "revision conflict"):
                    calls[operation]()
                self.assertNotIn(source["entity_id"], self.table.items)

    def test_legacy_personal_flow_without_revision_and_with_preexisting_upload(self):
        source = project_record(pending_upload_key="pending-uploads/before-deploy.mixroom",
            pending_upload=True, pending_upload_size_bytes=len(self.body), target_document_key="latest.mixroom")
        self.table.items = {source["entity_id"]: source}
        self.objects.objects[("projects", source["pending_upload_key"])] = self.body
        result = self.repository.complete_personal_cloud_project_upload("owner", "cp-1")
        self.assertEqual(result["document_revision"], 5)
        upload = self.repository.create_cloud_project_upload("owner", {"project_id": "cp-1", "size_bytes": len(self.body)})
        self.assertIn("upload_url", upload)
        self.assertNotIn("ContentMD5", self.objects.urls[upload["upload_url"]])
        self.repository.abort_personal_cloud_project_upload("owner", "cp-1")
        self.assertEqual(self.project()["document_revision"], 5)
        self.assertFalse(self.project()["pending_upload"])

    def test_legacy_unpublished_abort_and_owner_delete_succeed(self):
        source = project_record(document_key="", pending_upload_key="pending-uploads/old.mixroom")
        self.table.items = {source["entity_id"]: source}
        self.repository.abort_personal_cloud_project_upload("owner", "cp-1")
        self.assertNotIn(source["entity_id"], self.table.items)
        self.table.items[source["entity_id"]] = project_record()
        with mock.patch.object(repository_module, "supports_object_versions", return_value=False):
            self.repository.delete_personal_cloud_project("owner", "cp-1")
        self.assertNotIn(source["entity_id"], self.table.items)

    def test_legacy_workspace_editor_flow_preserves_creator_and_bodyless_completion(self):
        self.table.items["workspace#ws-1"] = {"entity_id": "workspace#ws-1", "entity_type": "workspace", "workspace_id": "ws-1", "organization_id": "org-1"}
        self.project().update(workspace_id="ws-1", organization_id="org-1", visibility="workspace")
        self.repository.get_workspace = lambda _: {
            "workspace_id": "ws-1", "organization_id": "org-1", "user_id": "owner",
            "status": "active", "visibility": "organization", "default_project_privacy": "workspace",
        }
        self.repository.get_organization = lambda _: {
            "organization_id": "org-1", "status": "active", "shared_workspace_enabled": True,
        }
        self.repository.list_memberships = lambda **_: [{
            "entity_type": "membership", "organization_id": "org-1", "user_id": "editor",
            "status": "active", "role": "member",
        }]
        result = self.repository.create_cloud_project_upload("editor", {
            "project_id": "cp-1", "workspace_id": "ws-1", "size_bytes": len(self.body),
        })
        self.assertEqual(result["user_id"], "owner")
        self.objects.objects[("projects", result["pending_upload_key"])] = self.body
        completed = self.repository.complete_personal_cloud_project_upload("editor", "cp-1")
        self.assertEqual(completed["document_revision"], 5)
        self.assertEqual(completed["user_id"], "owner")
        self.assertEqual(completed["workspace_id"], "ws-1")
        self.repository.abort_personal_cloud_project_upload("editor", "cp-1")
        self.assertFalse(self.project()["pending_upload"])


if __name__ == "__main__":
    unittest.main()
