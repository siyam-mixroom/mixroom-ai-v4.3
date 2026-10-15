"""Internal scheduled maintenance; no HTTP integration or sharing activation."""
from common.cloud_project_maintenance import CloudProjectMaintenance
from common.collaboration_repository import CollaborationRepository
from common.monitoring import init_sentry

init_sentry("mixroom-cloud-project-maintenance")


def handler(event, context):
    return CloudProjectMaintenance(CollaborationRepository()).run()
