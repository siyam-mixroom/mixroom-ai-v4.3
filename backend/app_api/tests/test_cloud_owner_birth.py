"""Fresh identities get empty accounting; migrated identities never do."""
import unittest
from unittest import mock

import test_native_auth as auth_tests

native_auth = auth_tests.native_auth


class BirthRepository(auth_tests._FakeRepo):
    def __init__(self):
        super().__init__()
        self.births = []

    def create_auth_account_with_cloud_quota(self, record):
        if record["user_id"] in self.accounts:
            raise RuntimeError("Identity already exists")
        self.births.append(record["user_id"])
        self.put_auth_account(record)


class CloudOwnerBirthTests(unittest.TestCase):
    def test_fresh_email_account_seeds_accounting_before_verification(self):
        repo = BirthRepository()
        with mock.patch.object(native_auth, "find_legacy_cognito_user_by_email", return_value=None), \
                mock.patch.object(native_auth, "_send_verification_email"):
            result = native_auth.register_email_account(repo, email="fresh@example.com",
                password="StrongPassword123!", display_name="Fresh")
        self.assertEqual(repo.births, [result["user"]["userId"]])
        self.assertFalse(repo.accounts[repo.births[0]]["email_verified"])
        self.assertEqual(repo.sessions, {})

    def test_existing_unverified_email_account_does_not_reset_accounting(self):
        repo = BirthRepository()
        repo.put_auth_account({"user_id": "existing", "email": "existing@example.com",
            "email_lc": "existing@example.com", "auth_provider": "email", "email_verified": False})
        with mock.patch.object(native_auth, "find_legacy_cognito_user_by_email", return_value=None), \
                mock.patch.object(native_auth, "_send_verification_email"):
            native_auth.register_email_account(repo, email="existing@example.com",
                password="StrongPassword123!")
        self.assertEqual(repo.births, [])

    def test_fresh_social_account_seeds_accounting(self):
        repo = BirthRepository()
        with mock.patch.object(native_auth, "find_legacy_cognito_user_by_email", return_value=None):
            result = native_auth.upsert_social_account(repo, provider="google", subject="new-subject",
                email="fresh@example.com", email_verified=True)
        self.assertEqual(repo.births, [result["account"]["user_id"]])

    def test_social_migration_with_existing_profile_does_not_seed_zero_usage(self):
        repo = BirthRepository()
        repo.profiles["existing"] = {"user_id": "existing", "email": "existing@example.com",
            "email_lc": "existing@example.com", "created_at": "2025-01-01T00:00:00Z"}
        with mock.patch.object(native_auth, "find_legacy_cognito_user_by_email", return_value=None):
            result = native_auth.upsert_social_account(repo, provider="google", subject="old-subject",
                email="existing@example.com", email_verified=True)
        self.assertEqual(result["account"]["user_id"], "existing")
        self.assertEqual(repo.births, [])

    def test_fresh_identity_collision_preserves_existing_account_and_profile(self):
        repo = BirthRepository()
        old = {"user_id": "collision", "email": "old@example.com", "email_lc": "old@example.com",
            "auth_provider": "email", "email_verified": True}
        repo.put_auth_account(old)
        repo.profiles["collision"] = {"user_id": "collision", "display_name": "Preserve"}
        with mock.patch.object(native_auth, "_new_user_id", return_value="collision"), \
                mock.patch.object(native_auth, "find_legacy_cognito_user_by_email", return_value=None), \
                mock.patch.object(native_auth, "_send_verification_email") as send:
            with self.assertRaises(RuntimeError):
                native_auth.register_email_account(repo, email="different@example.com",
                    password="StrongPassword123!")
        self.assertEqual(repo.accounts["collision"], old)
        self.assertEqual(repo.profiles["collision"]["display_name"], "Preserve")
        send.assert_not_called()

    def test_uncertain_birth_retains_account_and_retry_does_not_seed_again(self):
        repo = BirthRepository()
        create = repo.create_auth_account_with_cloud_quota
        def lost_response(record):
            create(record)
            raise RuntimeError("Response lost after commit")
        with mock.patch.object(repo, "create_auth_account_with_cloud_quota", side_effect=lost_response), \
                mock.patch.object(native_auth, "find_legacy_cognito_user_by_email", return_value=None), \
                mock.patch.object(native_auth, "_send_verification_email") as send:
            with self.assertRaises(RuntimeError):
                native_auth.register_email_account(repo, email="fresh@example.com",
                    password="StrongPassword123!")
            send.assert_not_called()
        retained = repo.births[0]
        self.assertIn(retained, repo.accounts)
        with mock.patch.object(native_auth, "find_legacy_cognito_user_by_email", return_value=None), \
                mock.patch.object(native_auth, "_send_verification_email"):
            result = native_auth.register_email_account(repo, email="fresh@example.com",
                password="StrongPassword123!")
        self.assertEqual(result["user"]["userId"], retained)
        self.assertEqual(repo.births, [retained])


if __name__ == "__main__":
    unittest.main()
