import copy
import unittest
from types import SimpleNamespace
from unittest import mock

import support  # noqa: F401
from botocore.exceptions import ClientError
from src.common.cloud_project_maintenance import CloudProjectMaintenance, CURSOR_ID, GRACE_SECONDS
from src.common.cloud_project_quota import CloudProjectQuota
from src.common import collaboration_repository as repository_module
from test_cloud_project_upload_sessions import UploadFixture, error


class CloudMaintenanceTests(UploadFixture):
    def setUp(self):
        super().setUp()
        self.maintenance = CloudProjectMaintenance(self.repository)
        self.deleted_versions = []
        self.objects.get_paginator = mock.Mock(side_effect=self.paginator)
        self.objects.delete_objects = mock.Mock(side_effect=self.delete_objects)

    def paginator(self, operation):
        def paginate(*, Bucket, Prefix):
            keys = sorted(key for bucket, key in self.objects.objects if bucket == Bucket and key.startswith(Prefix))
            if operation == "list_object_versions":
                return [{"Versions": [{"Key": key, "VersionId": version} for key in keys for version in ("v1", "v2")],
                         "DeleteMarkers": [{"Key": key, "VersionId": "marker"} for key in keys]}]
            return [{"Contents": [{"Key": key} for key in keys]}]
        return SimpleNamespace(paginate=paginate)

    def delete_objects(self, *, Bucket, Delete):
        self.deleted_versions.extend(Delete["Objects"])
        for item in Delete["Objects"]:
            self.objects.objects.pop((Bucket, item["Key"]), None)
        return {}

    def age(self):
        self.clock += GRACE_SECONDS

    def ledger(self):
        return self.table.items[CloudProjectQuota.key("owner")]

    def test_expiry_releases_once_and_cleanup_waits_for_grace(self):
        self.payload["size_bytes"] = 180
        self.initialize()
        self.objects.objects[("projects", self.session()["staging_key"])] = b"staged"
        self.clock += 3600
        self.maintenance.process(copy.deepcopy(self.session()))
        self.assertEqual(self.session()["status"], "expired")
        self.assertEqual(self.ledger()["reserved_bytes"], 0)
        # A still usable/replayed URL can leave new staging bytes after closure.
        self.objects.objects[("projects", self.session()["staging_key"])] = b"replayed"
        self.maintenance.process(copy.deepcopy(self.session()))
        self.objects.delete_objects.assert_not_called()
        self.age()
        self.maintenance.process(copy.deepcopy(self.session()))
        self.assertEqual({item["VersionId"] for item in self.deleted_versions}, {"v1", "v2", "marker"})
        self.assertEqual(self.ledger()["reserved_bytes"], 0)

    def test_s3_cleanup_keeps_winner_and_all_previously_published_keys(self):
        self.upload()
        first = self.complete()
        self.upload(operation_id="second", expected_revision=5)
        second = self.complete("second")
        prefix = first["document_key"].rsplit("/", 1)[0] + "/"
        orphan = prefix + "unused.mixroom"
        self.objects.objects[("projects", orphan)] = b"unused"
        self.objects.objects[("projects", self.session()["staging_key"])] = b"reused"
        self.age()
        self.maintenance.process(copy.deepcopy(self.session()))
        self.assertIn(("projects", first["document_key"]), self.objects.objects)
        self.assertIn(("projects", second["document_key"]), self.objects.objects)
        self.assertNotIn(("projects", orphan), self.objects.objects)
        self.assertNotIn(first["document_key"], {d["Key"] for d in self.deleted_versions})

    def test_r2_cleanup_and_partial_deletion_retry(self):
        with mock.patch.object(repository_module.config, "CLOUD_PROJECT_STORAGE_PROVIDER", "r2"), \
                mock.patch.object(repository_module.config, "CLOUD_PROJECT_R2_ENDPOINT_URL", "https://objects.example"):
            self.upload()
            first = self.complete()
            orphan = first["document_key"].rsplit("/", 1)[0] + "/orphan.mixroom"
            self.objects.objects[("projects", orphan)] = b"unused"
            self.age()
            self.objects.delete_objects.side_effect = lambda **_: {"Errors": [{"Key": orphan, "Code": "InternalError"}]}
            with self.assertRaisesRegex(RuntimeError, "partially"):
                self.maintenance.process(copy.deepcopy(self.session()))
            self.objects.delete_objects.side_effect = self.delete_objects
            self.maintenance.process(copy.deepcopy(self.session()))
            self.assertNotIn(("projects", orphan), self.objects.objects)
            self.assertIn(("projects", first["document_key"]), self.objects.objects)
            self.assertTrue(all("VersionId" not in item for item in self.deleted_versions))

    def test_r2_secret_routing_change_skips_all_destructive_cleanup(self):
        with mock.patch.object(repository_module.config, "CLOUD_PROJECT_STORAGE_PROVIDER", "r2"), \
                mock.patch.object(repository_module.config, "CLOUD_PROJECT_R2_ENDPOINT_URL", "https://objects.example"):
            self.upload()
            result = self.complete()
            orphan = result["document_key"].rsplit("/", 1)[0] + "/orphan.mixroom"
            self.objects.objects[("projects", orphan)] = b"retain"
            self.age()
            self.objects.meta.endpoint_url = "https://another-account.example"
            self.maintenance.process(copy.deepcopy(self.session()))
            self.objects.get_paginator.assert_not_called()
            self.objects.delete_objects.assert_not_called()
            self.assertIn(("projects", orphan), self.objects.objects)
            self.objects.meta.endpoint_url = "https://objects.example"
            self.maintenance.process(copy.deepcopy(self.session()))
            self.assertNotIn(("projects", orphan), self.objects.objects)
            self.assertIn(("projects", result["document_key"]), self.objects.objects)

    def test_invalid_group_closes_pending_session_without_waiting_for_expiry(self):
        self.payload["size_bytes"] = 180
        self.initialize()
        self.table.items["cloud_project_group#cp-1"]["access_version"] += 1
        self.maintenance.process(copy.deepcopy(self.session()))
        self.assertEqual(self.session()["status"], "conflicted")
        self.assertEqual(self.ledger()["reserved_bytes"], 0)

    def test_maintenance_racing_completion_retains_publication(self):
        self.upload()
        stale = copy.deepcopy(self.session())
        self.clock += 3600
        # Another caller completed before maintenance obtained its candidate.
        self.clock -= 3600
        winner = self.complete()
        self.clock += 3600
        self.maintenance.process(stale)
        self.assertEqual(self.session()["status"], "completed")
        self.assertEqual(self.project()["document_key"], winner["document_key"])
        self.assertIn(("projects", winner["document_key"]), self.objects.objects)

    def test_configuration_changes_and_read_failure_skip_destructive_cleanup(self):
        self.upload()
        self.complete()
        self.age()
        with mock.patch.object(repository_module.config, "CLOUD_PROJECT_DOCUMENTS_BUCKET", "elsewhere"):
            self.maintenance.process(copy.deepcopy(self.session()))
        self.objects.get_paginator.assert_not_called()
        self.table.get_item = mock.Mock(side_effect=error("InternalServerError"))
        with self.assertRaises(ClientError):
            self.maintenance.process(copy.deepcopy(self.session()))
        self.objects.delete_objects.assert_not_called()

    def test_late_orphan_is_found_on_subsequent_sweep(self):
        self.upload()
        result = self.complete()
        self.age()
        self.maintenance.process(copy.deepcopy(self.session()))
        late = result["document_key"].rsplit("/", 1)[0] + "/late.mixroom"
        self.objects.objects[("projects", late)] = b"late"
        self.maintenance.process(copy.deepcopy(self.session()))
        self.assertNotIn(("projects", late), self.objects.objects)

    def test_missing_receipt_and_invalid_prefix_fail_closed(self):
        self.upload()
        self.complete()
        self.age()
        for changes in ({"result": {}}, {"staging_key": "pending-uploads/another-session"}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.maintenance.process({**self.session(), **changes})
        self.objects.delete_objects.assert_not_called()

    def test_bounded_pagination_resumes_and_cycles(self):
        self.initialize()
        session = copy.deepcopy(self.session())
        self.table.query = mock.Mock(side_effect=[
            {"Items": [session] * 100, "LastEvaluatedKey": {"entity_id": session["entity_id"]}},
            {"Items": [session]}, {"Items": []}])
        self.assertEqual(self.maintenance.run()["processed"], 100)
        self.assertEqual(self.maintenance.run()["processed"], 1)
        self.assertEqual(self.table.query.call_args.kwargs["ExclusiveStartKey"], {"entity_id": session["entity_id"]})
        self.maintenance.run()
        self.assertNotIn("ExclusiveStartKey", self.table.query.call_args.kwargs)
        self.assertEqual(self.table.query.call_args.kwargs["Limit"], 100)
        self.assertEqual(self.table.items[CURSOR_ID]["last_key"], {})

    def test_stale_index_session_is_reread_and_database_failure_is_retried_next_sweep(self):
        self.initialize()
        stale = copy.deepcopy(self.session())
        self.repository.abort_cloud_project_upload_session("owner", "save-1")
        self.table.query = mock.Mock(return_value={"Items": [stale]})
        with mock.patch.object(self.maintenance, "process") as process:
            self.maintenance.run()
            self.assertEqual(process.call_args.args[0]["status"], "aborted")


if __name__ == "__main__":
    unittest.main()
