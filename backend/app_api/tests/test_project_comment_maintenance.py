"""Scheduled entry point preserves upload maintenance and independent cleanup."""
import importlib
import unittest
from unittest import mock

import support  # noqa: F401


class ProjectCommentMaintenanceHandlerTests(unittest.TestCase):
    def setUp(self):
        self.handler = importlib.import_module("src.handlers.cloud_project_maintenance")

    def test_existing_schedule_runs_cleanup_even_with_comment_entry_disabled(self):
        module = self.handler
        with mock.patch.object(module, "CollaborationRepository") as repository, \
                mock.patch.object(module, "CloudProjectMaintenance") as uploads, \
                mock.patch.object(module, "ProjectCommentMaintenance") as comments, \
                mock.patch.object(module.config, "PROJECT_COMMENTS_TABLE", "comments"), \
                mock.patch.object(module.config, "CLOUD_PROJECT_COMMENTS_ENABLED", False):
            uploads.return_value.run.return_value = {"processed": 2, "failures": 0}
            comments.return_value.run.return_value = {"processed": 1, "deleted_records": 4, "failures": 0}
            result = module.handler({}, None)
            self.assertEqual(result, {"processed": 2, "failures": 0,
                "comments": {"processed": 1, "deleted_records": 4, "failures": 0}})
            comments.assert_called_once_with(repository.return_value)

    def test_cleanup_failure_preserves_upload_result_and_unconfigured_table_skips(self):
        module = self.handler
        with mock.patch.object(module, "CollaborationRepository"), \
                mock.patch.object(module, "CloudProjectMaintenance") as uploads, \
                mock.patch.object(module, "ProjectCommentMaintenance") as comments, \
                mock.patch.object(module.config, "PROJECT_COMMENTS_TABLE", "comments"):
            uploads.return_value.run.side_effect = lambda: {"processed": 2, "failures": 0}
            comments.return_value.run.side_effect = RuntimeError("comments unavailable")
            with self.assertLogs(module.__name__, level="ERROR"):
                self.assertEqual(module.handler({}, None), {"processed": 2, "failures": 0, "comments": {"failures": 1}})
            comments.reset_mock()
            with mock.patch.object(module.config, "PROJECT_COMMENTS_TABLE", ""):
                self.assertEqual(module.handler({}, None), {"processed": 2, "failures": 0})
            comments.assert_not_called()


if __name__ == "__main__":
    unittest.main()
