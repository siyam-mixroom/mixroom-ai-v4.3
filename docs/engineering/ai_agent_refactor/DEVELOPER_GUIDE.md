# Adding DAW tools and music services

Define a V4 DAW command's arguments, risk, execution class and outputs in `backend/ai_agent/contracts/command_catalog.json`. Frozen V3 schemas follow their own versioning rules. Add the deterministic Flutter handler through the preparation and transaction facade, and set `client_adapter` only once it can execute and verify the command. Run `make catalog` and `make contracts`. Exercise state digest, readback, undo, access and confirmation behavior in the fake DAW and Flutter tests.

For a query, define its validated parameters in `contracts/queries.json`, add a read-only editor handler and advertise it in the manifest. Describe how its source and truncation are represented. Use the existing native rendering interface for measured audio.

For a new musical generation capability, keep its request, structured output, validation, provider policy and budgeting server-side. Expose it through the primary graph's manifest-filtered tools. Composer's brief, renderer and validation chain is the reference. Use the existing transaction boundary and return structured evidence to the primary agent. Producer listening and provider evaluations are separate from deterministic tests.
