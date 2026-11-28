# AI agent security review

| Boundary | Enforcement |
|---|---|
| WebSocket principal | App API JWT validation, session revocation checks, token expiry, and pinned user, App API login, installation and project for resume. Flutter release connections use WSS. |
| Run and operation | Socket ownership is checked at receipt storage. Operation type and ID must match the saved request. The first response is kept. |
| Approval | Production approval requires a user response for the displayed plan and the DAW digest is rechecked. Destructive command approval binds to the checkpointed batch and its digest. |
| Mutation permission | The backend filters tools by manifest and mutation metadata. The editor independently revalidates current access, commands, project digest, transaction and readback. |
| Cancellation | Locked transitions keep a stale worker from committing another terminal state. The worker lease fences new commands and the editor retains responsibility for atomic work already in flight. |
| Data | Prompts, provider keys and generation policy stay server-side. Customer search uses the approved corpus. Socket payloads are bounded and large binary media stays out of the control channel. |

Resume is tied to an authenticated login, not a hardware attestation. Local app-support files store delivery metadata and receipts. Redis operation records expire after 24 hours and the local journal prunes old records. Pending mutation state after device, disk or Redis data loss remains an explicit reconciliation case. Provider monetary limits are checked between calls and can overshoot by in-flight provider work. Signed preview consent, artifact retention, and full host-platform suspension coverage still require review.
