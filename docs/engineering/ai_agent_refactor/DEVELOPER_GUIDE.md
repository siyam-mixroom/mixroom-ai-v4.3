# Adding DAW tools and music services

For a new DAW command, define its arguments, risk, execution class and outputs in `backend/ai_agent/contracts/new_commands.json`. For an existing V3 command, update the owning V3 schema only through its versioning rules. Run `make catalog` and `make contracts`. Add the deterministic Flutter handler through the current preparation and transaction facade. Advertise the command only on clients that can execute and verify it. Exercise its state digest, readback, undo, access and confirmation behavior in the fake DAW and Flutter tests.

For a query, define its validated parameters in `contracts/queries.json`, add a read-only editor handler and advertise it in the manifest. Describe how its source and truncation are represented. Use the existing native rendering interface for measured audio.

For a new musical generation capability, keep its request, structured output, validation, provider policy and budgeting server-side. Expose it through the primary graph's manifest-filtered tools. Composer's brief, renderer and validation chain is the reference. Use the existing transaction boundary and return structured evidence to the primary agent. Producer listening and provider evaluations are separate from deterministic tests.
