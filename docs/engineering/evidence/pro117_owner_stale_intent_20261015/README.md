# Owner save stuck after verified Open latest — 2026-10-15

## Reproduced problem

During user-led Mac/iPad testing, an Owner edit persisted locally but did not reach the recipient. Sync Now repeatedly offered Open latest. Read-only inspection found Auto mode enabled, an active Owner intent fixed at base 7, local/cloud revision 8, and an authoritative `SESSION_NOT_FOUND` for that old operation. No live records or project files were changed during diagnosis.

The coordinator retained and retried the old immutable snapshot after the user had already accepted a newer base through verified opening. Repeated initialization of the old base could not publish. This is a real recovery defect, not user error or a reason to weaken revision checks.

## Narrow correction

For retained Owner replacement intents without a receipt, when the same local/account/group/project binding has a newer accepted working base, check the old operation's authoritative status. Only `SESSION_NOT_FOUND` permits retiring the active journal. Atomically retain it as `superseded-intent.json` beside its unchanged immutable bundle; prepare a subsequent save using the local accepted base. Recheck the binding/session after the request. Do not adopt a listing revision, delete the old snapshot, change pending/uncertain/completed operations, or bypass upload gates. Creation, Editor and recovery-only paths retain their existing behavior.

## Verification and limits

The added regression failed before the correction and passes afterward. All 162 affected app checks pass across Owner publication, Editor publication, Editor Auto scheduling, receipt parsing, access refresh and DAW policy. New cases cover verified base advancement, status unavailability, an unchanged conflicted base and an initialized pending session. `git diff --check` passes. Existing localization is reused for the recovery error.

This correction has not yet been rebuilt/relaunched on the user's running Mac/iPad apps. No deployment, email send, push or remote PR occurred. The user remains in control of both apps; live save/delivery retesting follows installation of the corrected build. Existing full Auto/native evidence is not represented as execution of this correction.
