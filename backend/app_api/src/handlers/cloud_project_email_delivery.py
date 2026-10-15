"""Opt-in scheduled project email delivery; never modifies permissions."""
import logging

from common.cloud_project_email import CloudProjectEmailDelivery
from common.collaboration_repository import CollaborationRepository
from common.repository import BillingRepository

repo, accounts = CollaborationRepository(), BillingRepository()
log = logging.getLogger(__name__)


def handler(event, context):
    try:
        return CloudProjectEmailDelivery(repo, accounts).run()
    except Exception:
        log.warning("cloud_project_email_run_failed", extra={"outcome_code": "DEPENDENCY_FAILURE"})
        raise RuntimeError("Project email delivery unavailable.") from None
