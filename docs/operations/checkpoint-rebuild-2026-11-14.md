# Checkpoint migration for the 2026-11-14 rebuild

This is a historical procedure. The checkpoint repair script is in
`bkp/disconnected/scripts/`. Use the source revision that contains the old
Agent schema to run it.

This procedure applies only to the two checkpoints in the onboarding test home
created with core revision `05723b96c6ead47dec04fe69b1c34ad62f999c54`:

- `jido`, in namespace `jidoka/primary`, with no partition.
- `room_onboarding`, in namespace `jidoka/primary`, partition `chat`.

The original ReAct schema has a different object field order in separately
compiled artifacts. This changes the BEAM fingerprint. The saved data is format
3. Jido correctly rejects the changed code reference. This is separate from
old-format data support.

The fixed target core revision is
`047bf746330a2fbe7c3b25c045552e0303c97eaf`. The tool accepts only this exact
source and target pair. The core correction makes object and struct schema
field order deterministic.
It keeps the strict snapshot fingerprint check. Existing checkpoints need one
explicit migration from the original verified artifact to the fixed artifact.
After that migration, repeated clean builds must restore without another
migration.

## Maintenance boundary

`scripts/2026-11-14-checkpoint-rebuild.exs` is an offline operator tool. It is
outside the running application and does not add an application Runtime API or
an automatic startup migration. The tool uses public Jido persistence calls.
It does not edit database checkpoint bytes, replace saved fingerprint maps, or
skip snapshot validation.

Keep the server stopped. Retain a complete home backup. Use the original
verified compiled code for export. Use the fixed, pinned code for plan and
apply. The tool starts the application with runtime reconciliation disabled
only for offline maintenance, requires an empty Agent pool, and rejects a
listener on port 4002. Normal server startup keeps reconciliation enabled.

The export contains private Agent state. The tool creates export and plan
files with mode `0600` and refuses to overwrite an existing file. Read only
files created by this tool. Do not commit or share those files.

## Export, plan, and apply

Set `JIDO_HOME` to the original onboarding home for each command. Stop the
server before all commands. With the original verified artifact:

```sh
mix run --no-start scripts/2026-11-14-checkpoint-rebuild.exs export EXPORT_PATH
```

Export loads both checkpoints through normal strict Jido restore. It rejects
an unknown checkpoint inventory or an unfinished durable turn. It preserves
the Agent, identity, durable revision, Agent revision, and settled turn
metadata. Read-only record digests detect a changed source before migration.

After the fixed core pin and a clean build:

```sh
mix run --no-start scripts/2026-11-14-checkpoint-rebuild.exs plan EXPORT_PATH PLAN_PATH TARGET_CORE_SHA
```

Plan compares the complete saved definition with the current trusted product
or Chat definition. It canonicalizes only schema object and struct field
order through `Jido.Joi.canonicalize/1`. Ordered routes, effects, defaults,
versions, and all other data must match. The candidate must preserve exact
state and identity. The command writes a protected proposal, prints state
digests and changed code-reference module names, and prints a review digest.
It does not write any checkpoint.

Review the target core revision, definition comparison, identities, state
digests, and changed reference modules before apply. With the same fixed build:

```sh
mix run --no-start scripts/2026-11-14-checkpoint-rebuild.exs apply PLAN_PATH REVIEW_DIGEST
```

Apply checks the review digest, clean core checkout and exact target revision,
unchanged source records, current trusted definitions, and current code
references before the first write. It uses public `Persistence.save_agent/3`
with `expected_revision`, advances only the durable revision by one, and keeps
the Agent revision, definition version, state, and settled turn metadata.
Each write uses compare-and-swap. It then loads the result through normal
strict restore and checks exact equality. A stale proposal fails.

The two writes are not one database transaction. Keep all writers stopped.
If any write or verification fails, stop. Restore the complete home backup
before any retry, so the home cannot remain partly migrated. Inspect the
failure first. Do not repair individual checkpoint bytes. Retain the backup
and the proposal for that inspection.

## Required checks

After each clean build or stopped read-only startup check, verify the same
proposal without another migration:

```sh
mix run --no-start scripts/2026-11-14-checkpoint-rebuild.exs verify PLAN_PATH REVIEW_DIGEST
```

This command uses strict restore and checks the same state, metadata, and
revisions. It writes no checkpoint. Run it before any new live tool turn.

Run `mix precommit` and both storage target builds. Check the focused tests in
`test/maintenance/checkpoint_rebuild_test.exs`.

Start the server with the original home and the new default build. Verify the
owner, Agent definition and events, settings, Chat history, and a new tool call.
Then stop the server, remove the generated default build from the active
checkout, build again from source, and start with the same home. This second
startup must pass without another migration. Keep the server on the normal
build path so temporary artifact cleanup does not affect the next restart.

The same-root clean-build check does not establish compatibility across
arbitrary source roots or compiler versions. Such artifacts must pass the same
strict fingerprint checks or use an explicit reviewed migration.
