# MIDI-only upstream integration

## Compared revisions

Andrew’s [main branch](https://github.com/andrewlee116/mixroom-app/commit/ee72fe45aa92752731a822190d9cdc3b95a5b7c0) was fetched into a local audit ref at `ee72fe45aa92752731a822190d9cdc3b95a5b7c0`. The development repository's [main](https://github.com/siyam-mixroom/mixroom-ai-v4.3/commit/392549252c70ff682a75ca72bfeaaf36de916048) was `392549252c70ff682a75ca72bfeaaf36de916048`. Their shared ancestor was `6e25b4226e88074ba61a38f3a55cf3fe0b3580f6`. Andrew’s main changes 133 paths relative to that ancestor. The MIDI stack from development main to the reviewed #23 head changes 76 paths.

The codec and editor MIDI interchange commits `e959d11560864142510a70ccdfeeffd87d1db47e` and `ba4e878caccff44340c5ce84a94d6e8b30c6ae2d` are in development main. Andrew's main lacks those commits and the Standard MIDI File helper. Their tests and documentation are at `27236b11702282d05767fb5a3f314e131bec562d` and `72a3cd051d2d35271cfc9e0e3cac9103e897b632`.

A three-way dry run treating development main as the base for the MIDI delta
reported 19 conflicting paths. The follow-up audit used the integrated
hardening code at `00d18d81967eced136dd037ee520bcb37adb79b8`. It found native
bridge conflicts on Android, Apple and Windows, missing importer files, and
conflicts in the editor, MIDI tests and setup docs. The integrated delta
touches 101 paths relative to development main. Andrew’s education and
subscription changes are part of the receiving branch and need to survive the
port.

## Integration order

1. Create an isolated local integration branch from the newly fetched Andrew main. Port the bounded native Standard MIDI File codec and the ordinary editable import and export projection first. Resolve the bridge entry points against Andrew’s current plugin registration and native load APIs. Run the native codec assertions and independent Mido readback before adding the bank runtime.
2. Reapply the performance archive, clip bindings, edits, and safe export from #17 through #20 and #26. Port the editor and dialog hunks into Andrew’s code. Preserve his entitlement and education behavior. The optional V4 AI reference path in the development MIDI screen is outside this integration.
3. Port GM scheduling, device graph admission, the package verifier and concurrent-writer gates from #21 through #25 and #27. Reuse Andrew’s existing instrument fallback. Keep the release bank manifest empty and require the signed bundle asset and notice check when an approved bank becomes available.
4. Verify ordinary projects, future or unavailable archive recovery, cross-process revision fencing, independent compatible copies, cross-platform audio graphs, foreground gestures and worst-case device timing on the rebased stack. Confirm source-only cloud publication rejects advanced data until all older writers are gated at the server.
5. Review the resulting patch by path and by hunk. Keep V4 agent, Composer, provider, AI reference, and backend deployment changes outside the client integration. The development stack's four App API feature-flag files can be reviewed in a separately authorized server change. Keep rollout defaults off for the client handoff.

The following checks reproduce the comparison without changing the destination branch.

```sh
git fetch --no-tags https://github.com/andrewlee116/mixroom-app.git \
  refs/heads/main:refs/mixroom-audit/andrew-main
git merge-base refs/mixroom-audit/andrew-main 39254925
git diff --name-status 39254925..00d18d81967eced136dd037ee520bcb37adb79b8
git merge-tree --write-tree --name-only --merge-base=39254925 \
  refs/mixroom-audit/andrew-main 00d18d81967eced136dd037ee520bcb37adb79b8
```
