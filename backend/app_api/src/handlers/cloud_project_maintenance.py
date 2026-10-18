"""Internal scheduled maintenance; no HTTP integration or sharing activation."""
import logging

from botocore.exceptions import BotoCoreError, ClientError

from common import config
from common.cloud_project_maintenance import CloudProjectMaintenance
from common.collaboration_repository import CollaborationRepository
from common.monitoring import init_sentry
from common.project_comment_maintenance import ProjectCommentMaintenance

init_sentry("mixroom-cloud-project-maintenance")


def handler(event, context):
    repository = CollaborationRepository()
    result = CloudProjectMaintenance(repository).run()
    # Cleanup remains available with comments disabled. A comments failure must
    # not undo or prevent the existing upload-maintenance result.
    if config.PROJECT_COMMENTS_TABLE:
        try:
            result["comments"] = ProjectCommentMaintenance(repository).run()
        except (ClientError, BotoCoreError, ValueError, RuntimeError):
            logging.getLogger(__name__).exception("project_comment_maintenance_failed")
            result["comments"] = {"failures": 1}
    return result
