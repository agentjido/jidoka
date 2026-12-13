---
title: Migrate Jidoka to Ash Dual Storage - Plan
type: refactor
date: 2026-10-05
artifact_contract: ce-unified-plan/v1
artifact_readiness: implementation-ready
product_contract_source: ce-plan-bootstrap
execution: code
deepened: 2026-10-05
implemented: 2026-10-06
---

# Migrate Jidoka to Ash Dual Storage - Plan

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Move Jidoka-owned Agent persistence to Ash. Ship a Desktop artifact with SQLite and a Server artifact with PostgreSQL.
- **Authority order:** This plan, `AGENTS.md`, current public behavior in `lib/jidoka.ex`, current storage behavior in `lib/jidoka/agents/`, then selected patterns from `jidoka_v3`.
- **Execution profile:** Deep data-layer refactor with an in-place PostgreSQL cutover and a new SQLite installation path.
- **Stop conditions:** Stop if the first Server build would apply PostgreSQL DDL to `jidoka_agents` or `jidoka_agent_events`. Stop if the Server catalog does not match the approved legacy schema. Stop if an Ash Resource, Ash error, or Repo call must enter the public transport boundary. Stop if a test proves that one artifact can open both database types.
- **Tail ownership:** The implementation owns code, migrations, release commands, tests, operator notes, and the first maintenance cutover. It does not own Desktop-to-Server synchronization.

---

## Final Implementation Amendment

This amendment replaces earlier plan text where the two conflict.

- Jido checkpoint bytes use `AshJido.Persistence.Adapter` from `ash_jido`
  3.0.0-beta.1. `Jidoka.Storage.JidoStore` maps the official adapter to the
  existing `jido_persistence_records` table.
- The PostgreSQL migration, table shape, checkpoint bytes, and write-token
  behavior do not change. The frozen Ecto path remains only in upgrade tests.
- `Jidoka.Storage` owns target, Repo, path, release, and AshJido store settings.
  It has one child module: `Jidoka.Storage.JidoStore`.
- Release-only work uses `Jidoka.Release.Migrator`, `Jidoka.Release.Backup`, and
  `Jidoka.Release.Audit`. Schema checks are part of the migrator.
- The Desktop OS lock and its launcher protocol are removed. SQLite uses one
  Repo connection. Restore requires the application and Repo to be stopped.
- `Jidoka.Agents.Replay` is the pure event replay module. The Agent event and
  projection model does not change.
- Migration drift checks include `Jidoka.Agents.Domain` and `Jidoka.Storage`.

This amendment supersedes R22 and KTD10 lock requirements. It also supersedes
references to `Jido.Persistence.Ecto` as the runtime checkpoint adapter.

---

## Product Contract

### Summary

Jidoka will use Ash as the persistent domain model for Agent definitions and Agent events.
The Desktop build will store all durable data in one local SQLite database.
The Server build will continue to use PostgreSQL and will preserve all current records in place.
Each running system will have one compiled storage backend.

### Problem Frame

The current application has a small Ecto persistence layer, but it assumes PostgreSQL.
`Jidoka.Repo.Postgres` uses `Ecto.Adapters.Postgres`.
`Jidoka.Agents.Projection` uses `FOR UPDATE` and PostgreSQL table locks.
The test harness also assumes PostgreSQL and direct Ecto schemas.

The older `jidoka_v3` codebase shows a useful split between deployment target, startup policy, storage ownership, and public domain behavior.
It does not show dual Ash data layers because its durable Desktop and hosted targets both use PostgreSQL.
This plan reuses its boundaries, not its umbrella layout or its PostgreSQL-only storage profile.

### Actors

- A1. **Desktop user:** Runs one local Jidoka instance and expects durable data under one stable local data root.
- A2. **Server operator:** Builds, migrates, deploys, backs up, and recovers the PostgreSQL product.
- A3. **Jidoka client:** Uses the transport-neutral `Jidoka` API through LiveView or a future transport.
- A4. **Jido runtime:** Owns live Agent processes, topology state, and checkpoint bytes through `Jido.Persistence.Ecto`.

### Requirements

**Domain ownership and public behavior**

- R1. Ash Resources must own the persistent `jidoka_agents` and `jidoka_agent_events` models.
- R2. Jido must keep ownership of `jido_persistence_records` through `Jido.Persistence.Ecto` and the selected Repo.
- R3. `Jidoka.create_agent/1`, `save_agent/1`, `start_agent/1`, `list_agents/0`, `get_agent/1`, `call/4`, `status/0`, and `rebuild_agent_projection/0` must keep their documented result shapes and error categories.
- R4. Ash Resources and Ash errors must stay behind the `Jidoka.Agents` domain boundary.
- R5. The Web layer, startup code, and future transports must not call an Ash Resource or Repo directly.

**Storage targets**

- R6. The Desktop artifact must compile with AshSqlite and must open `state/jidoka.sqlite3` under `JIDOKA_HOME`, with `~/.jido` as the default home.
- R7. The Server artifact must compile with AshPostgres and must require a PostgreSQL connection.
- R8. A running artifact must not select, change, or accept a datastore through a request, Agent option, or runtime feature flag.
- R9. Startup and release commands must reject a deployment target that does not match the compiled storage target.

**Data integrity and recovery**

- R10. The first Ash Server release must preserve the current PostgreSQL tables, columns, values, constraints, indexes, migration version, and all existing rows in place.
- R11. Saving an Agent must append `agent.created` and create its disabled projection in one transaction.
- R12. Starting an Agent must append at most one `agent.started` event and enable the projection in one transaction.
- R13. Repeated or concurrent start requests must return the same enabled Agent and must leave one version-2 event.
- R14. Seed import must validate the complete input and write all missing Agents in one transaction.
- R15. Projection rebuild must replace the projection completely or leave the prior projection unchanged.
- R16. Jidoka definition transactions and Jido topology or checkpoint transactions must stay separate and must not be described as one atomic commit.
- R17. After a failed Jido topology update, the enabled Agent projection must remain the durable desired state that startup loading can reconcile.

**Migrations and operations**

- R18. PostgreSQL and SQLite must have separate migration and Ash snapshot paths.
- R19. Migrations must complete before normal application startup.
- R20. Server migration must be an explicit release operation.
- R21. When Desktop has pending migrations, preparation must create and validate a safe backup before it applies the packaged migrations.
- R22. One owner must hold the canonical Desktop data-root lock from preparation until the application stops, and a second process must not open that data root.
- R23. The first Server Ash deployment must stop old Ecto writers and must keep the new node outside traffic until the read-only cutover audit passes.

**Verification and scope**

- R24. One datastore-neutral conformance suite must run against both compiled targets.
- R25. A PostgreSQL upgrade fixture must prove that current records survive the Ash cutover and that the prior Ecto path can extend rows written by Ash.
- R26. A Desktop lifecycle fixture must prove fresh install, restart, backup, restore, migration, and checkpoint recovery.
- R27. Desktop-to-Server transfer, synchronization, and live backend switching are not part of this work.

### Key Flows

- F1. **Build one artifact**
  - **Trigger:** A builder selects `MIX_TARGET=desktop` or `MIX_TARGET=server`.
  - **Actors:** A2.
  - **Steps:** Mix compiles the selected Ash data layer and Repo identity. Mix writes the target to the artifact. The release build keeps compile-environment validation enabled.
  - **Outcome:** The artifact contains one storage implementation and one matching release name.
  - **Covered by:** R6-R9.

- F2. **Upgrade an existing Server**
  - **Trigger:** A2 installs the first Ash Server release.
  - **Actors:** A2, A4.
  - **Steps:** Stop traffic and old writers. Create and restore-test a PostgreSQL backup. Run the exact catalog check and the unchanged migration chain. Start one new node outside traffic. Compare canonical row digests, event continuity, pure in-memory replay, and checkpoint byte digests. Open limited traffic only after all read-only checks pass.
  - **Outcome:** Existing rows are available through Ash with no product-table DDL in this cutover. Old and new writers never overlap.
  - **Covered by:** R10, R18-R20, R23, R25.

- F3. **Start or upgrade Desktop**
  - **Trigger:** A1 starts the Desktop product.
  - **Actors:** A1, A4.
  - **Steps:** Resolve the canonical local data root and get one OS lock. Keep that lock through the full application lifetime. If migrations are pending, create a `VACUUM INTO` backup at a new temporary path and validate it through a separate connection. Check source integrity and free space. Apply packaged migrations. Run schema and integrity checks. Start the application and load enabled Agents.
  - **Outcome:** Desktop opens one validated SQLite database, or it stops with the last good database and backup still recoverable.
  - **Covered by:** R6, R9, R19, R21, R22, R26.

- F4. **Save and start an Agent**
  - **Trigger:** A3 calls `save_agent/1`, `start_agent/1`, or `create_agent/1`.
  - **Actors:** A3, A4.
  - **Steps:** Jidoka lowers the document. The Store commits the Agent event and projection. Jidoka then asks the Jido topology to materialize the enabled Agent in a separate operation.
  - **Outcome:** Database behavior is equal on both targets. A later Jido failure keeps the current `agent_saved_but_not_started` result.
  - **Covered by:** R3-R5, R11-R17.

- F5. **Rebuild the projection**
  - **Trigger:** A3 or an operator calls `rebuild_agent_projection/0`.
  - **Actors:** A2, A3.
  - **Steps:** The Store gets the backend-specific exclusive write lock. It reads and validates the complete event stream. It replaces the projection in the same transaction.
  - **Outcome:** Rebuild returns Agent and event counts. Any invalid event or write failure restores the prior projection.
  - **Covered by:** R15, R24.

### Acceptance Examples

- AE1. **PostgreSQL in-place upgrade**
  - **Covers:** R10, R23, R25.
  - **Given:** A database created by `priv/repo/postgres/migrations/20261004180608_create_jidoka_persistence.exs` contains Agent rows, Agent events, and Jido checkpoint bytes.
  - **When:** The first Ash Server release runs its migration and schema checks.
  - **Then:** It changes no catalog object or migration-ledger row, reads the same records through `Jidoka`, passes a semantic pure-replay audit, appends the next event in qualification, and leaves the checkpoint bytes unchanged.

- AE2. **Concurrent start parity**
  - **Covers:** R12, R13, R24.
  - **Given:** One saved Agent is disabled at version 1.
  - **When:** Two callers start it at the same time.
  - **Then:** Both callers receive the enabled Agent at version 2, and the event stream contains one `agent.started` event.

- AE3. **Failed projection rebuild**
  - **Covers:** R15, R24.
  - **Given:** The event stream contains an unsupported event after a valid Agent projection.
  - **When:** A caller rebuilds the projection.
  - **Then:** Rebuild returns the existing invalid-event error shape, and the complete prior projection remains unchanged.

- AE4. **Separate Jido commit**
  - **Covers:** R16, R17.
  - **Given:** The Agent start transaction commits and the Jido topology update then fails.
  - **When:** `create_agent/1` returns.
  - **Then:** It returns `{:error, {:agent_saved_but_not_started, id, reason}}`, and the next startup can load the enabled Agent.

- AE5. **Target mismatch**
  - **Covers:** R8, R9.
  - **Given:** A Desktop artifact receives Server startup configuration, or a Server artifact receives a SQLite file path.
  - **When:** Startup or the migration command validates the target.
  - **Then:** It stops before the Repo starts and reports the compiled target and the rejected configuration category without printing credentials.

- AE6. **Desktop restart and restore**
  - **Covers:** R21, R22, R26.
  - **Given:** Desktop has an enabled Agent and a committed Jido checkpoint.
  - **When:** The product restarts, or the user restores a validated backup to a staging path while Jidoka is stopped and the data-root lock is held.
  - **Then:** Jidoka quarantines the old database set, installs the validated database, passes readiness, restores the checkpoint, and loads the enabled Agent once.

### Success Criteria

- Both release targets compile from the same source tree and start only their selected Repo.
- Both targets pass the same public Agent lifecycle and persistence conformance suite.
- The first Server cutover generates PostgreSQL snapshots only and applies no product-table DDL.
- The Server upgrade fixture keeps IDs, row counts, event order, JSON values, timestamps, and checkpoint bytes.
- The prior Ecto reader can read and extend rows written by the first Ash Server release.
- Desktop migration, WAL-safe backup, staged restore, continuous data-root lock, contention, and restart tests pass with a real SQLite file.
- No persistent Jidoka Ecto schema remains. `Jido.Persistence.Ecto.Record` and the embedded LiveView form may continue to use Ecto.

### Scope Boundaries

**Now**

- Migrate `Jidoka.Agents.Agent` and `Jidoka.Agents.AgentEvent` to Ash.
- Add fixed Desktop and Server build targets.
- Add target-specific repositories, migrations, release commands, tests, and recovery instructions.
- Keep the current Jido persistence adapter on the selected Repo.

**Deferred**

- Add Session or other future product resources to the Ash Domain.
- Add online rolling compatibility between the old Ecto writer and the new Ash writer.
- Add a Desktop-to-Server export, import, or synchronization protocol.

**Never in this boundary**

- Let an Agent, request, UI action, or transport select the datastore.
- Expose generic Ash CRUD as the Jidoka product API.
- Copy the `jidoka_v3` umbrella, PostgreSQL bundle, or database extensions into this repository.

---

## Planning Contract

### Key Technical Decisions

- KTD1. **Migrate Jidoka-owned persistent domain data to Ash.** (session-settled: user-directed — chosen over an Ecto-only implementation because Ecto was an intermediate step and Ash supports the longer-term domain model.) `Jidoka.Agents.Agent` and `Jidoka.Agents.AgentEvent` become Ash Resources in one `Jidoka.Agents.Domain`. `Jido.Persistence.Ecto.Record` does not become an Ash Resource. Governs R1-R5.

- KTD2. **Ship separate fixed Desktop and Server artifacts.** (session-settled: user-directed — chosen over live datastore switching because the Ash data layer is compiled into each Resource and a running system must use one datastore.) Use `MIX_TARGET=desktop` and `MIX_TARGET=server`. Keep `dev`, `test`, and `prod` as build environments. Do not create Desktop or Server Mix environments. Governs R6-R9.

- KTD3. **Use shared Resources and separate Repo modules.** The Server Resource build selects `AshPostgres.DataLayer` and `Jidoka.Repo.Postgres`. The Desktop Resource build selects `AshSqlite.DataLayer` and `Jidoka.Repo.Sqlite`. Both adapter extensions and both adapter DSL sections can exist in the shared Resource source. A private table-free Resource must prove this pattern under both targets before persistent schemas change. Governs R1, R6, R7, R24.

- KTD4. **Keep one compile-selected storage specification.** `config_target/0` produces one immutable value with the storage target, data layer, Repo, migration path, and snapshot path. Resources, `ecto_repos`, application children, `Jidoka.Jido`, Mix tasks, and release operations must read that value. `JIDOKA_TARGET` is a validation input only. Runtime configuration supplies only a PostgreSQL URL or `JIDOKA_HOME`. Release compile-environment validation stays enabled. Governs R8, R9.

- KTD5. **Keep Ash behind a closed Agent Store.** `Jidoka.Agents.Store` owns reads and closed transactions for save, start, import, list, get, enabled loading, and rebuild. It returns a plain stored-Agent value and stable Jidoka errors. `Jidoka.Agents` joins those values to Jido runtime state and returns the current public maps. Web and future external transports use `Jidoka`. `Jidoka.Agents.Startup` is an internal application service that can coordinate the Store and Jido, but it cannot call a Resource or Repo. Governs R3-R5, R11-R15.

- KTD6. **Use one selected Repo for both authorities, with separate commits.** The selected Repo contains the Ash-owned Jidoka tables and the Jido-owned checkpoint table. The Ash transaction ends before any Jido call starts. Jido keeps its own compare-and-swap transactions through `Jido.Persistence.Ecto`. The enabled projection is the durable reconciliation intent after failure before the first Jido call, after checkpoint compare-and-swap, or after member addition. Recovery retries through startup reconciliation and never rolls back across the two authorities. Governs R2, R16, R17.

- KTD7. **Adopt PostgreSQL in place with an independent catalog gate.** Keep `priv/repo/postgres/migrations/20261004180608_create_jidoka_persistence.exs`, its version, and the existing `schema_migrations` ledger. Compare normalized PostgreSQL catalogs from a legacy-migration database and a throwaway Ash-generated schema. The comparison includes columns, types and precision, null rules, defaults, keys, constraint names and definitions, index names and order, event sequence ownership, the Jido table, and the migration ledger. Commit `priv/repo/postgres/resource_snapshots` only after this comparison passes. Snapshots do not change the ledger and are not proof by themselves. Governs R10, R18, R23, R25.

- KTD8. **Give SQLite its own complete schema history.** Put Desktop migrations and snapshots under `priv/repo/sqlite`. The first chain creates `jido_persistence_records` with `Jido.Persistence.Ecto.Migration.up(version: 1)` and creates the two Jidoka tables from the shared Ash Resources. The Desktop database path is `JIDOKA_HOME/state/jidoka.sqlite3`, with `~/.jido` as the default home. Governs R2, R6, R18, R26.

- KTD9. **Use one transaction API and one ordered maintenance-lock protocol.** `Jidoka.Repo.Sqlite.write_transactions?/0` must return `true`. Each multi-record command uses one `Ash.transact/3` call with AgentEvent and Agent, and both Resources must resolve to the same selected Repo. SQLite uses `pool_size: 1`, `default_transaction_mode: :immediate`, a Repo timeout of 15 seconds, and a busy timeout of 20 seconds. PostgreSQL save, start, and import get one shared transaction-level advisory maintenance lock before any table access. Rebuild gets the exclusive form of the same lock first. Any per-Agent locks use sorted Agent IDs after the maintenance lock. A unique event identity and conflict reread protect idempotent start on both stores. Governs R11-R15.

- KTD10. **Run migrations outside normal application boot under one continuous Desktop lock.** Server operators use a release migration command. One long-lived Desktop launcher resolves symlinks, gets an OS advisory lock from the canonical data-root path, and holds it through preparation and the full BEAM lifetime. A PID file is diagnostic only. For a pending migration, the launcher creates a new `VACUUM INTO` backup, validates it through a separate connection, and publishes it without overwriting the last good backup. Restore validates a staging file, quarantines the current database and sidecars, and replaces the live file only while the Repo is stopped and the same lock is held. A failed migration restores the verified backup instead of using a down migration on user data. Governs R19-R22.

- KTD11. **Use a traffic-gated maintenance cutover with a tested rollback boundary.** Old Ecto writers and new Ash writers do not run together. Before the Ash build accepts writes, code-only rollback can restart the old build. After an Ash write, code-only rollback is allowed only when the backward-write fixture proves that the old Ecto build can read and extend Ash-written rows. Otherwise the operator must restore the tested backup and accept loss of writes after its recovery point. Keep the Jido version and checkpoint codec fixed for this cutover unless a separate compatibility test passes. Governs R10, R23, R25.

### High-Level Technical Design

The diagram shows the required boundary. It does not prescribe internal function names.

```mermaid
flowchart TB
  Source[Shared Jidoka source] --> DesktopBuild[MIX_TARGET desktop]
  Source --> ServerBuild[MIX_TARGET server]

  DesktopBuild --> DesktopArtifact[Desktop release]
  ServerBuild --> ServerArtifact[Server release]

  DesktopArtifact --> DesktopGuard[Target and data-root guard]
  ServerArtifact --> ServerGuard[Target and database-URL guard]

  DesktopGuard --> Sqlite[SQLite Repo]
  ServerGuard --> PostgresRepo[PostgreSQL Repo]

  Api[Jidoka public API] --> Agents[Jidoka.Agents]
  Agents --> Store[Closed Agent Store]
  Store --> Domain[Ash Agent Domain]
  Domain --> Sqlite
  Domain --> PostgresRepo

  Jido[Jido runtime] --> Persistence[Jido.Persistence.Ecto]
  Persistence --> Sqlite
  Persistence --> PostgresRepo
```

The write sequence keeps product intent and runtime materialization separate.

```mermaid
sequenceDiagram
  participant Client
  participant Jidoka
  participant Store
  participant Repo
  participant Jido

  Client->>Jidoka: save or start Agent
  Jidoka->>Store: closed storage command
  Store->>Repo: begin selected-backend transaction
  Store->>Repo: append event and update projection
  Repo-->>Store: commit
  Store-->>Jidoka: plain stored Agent
  Jidoka->>Jido: reconcile desired topology
  alt Jido update succeeds
    Jido-->>Client: public Agent view
  else Jido update fails after commit
    Jidoka-->>Client: saved-but-not-started error
  end
```

### Storage Compatibility Contract

| Record | Logical value | PostgreSQL representation | SQLite representation | Required invariant |
| --- | --- | --- | --- | --- |
| Agent identity | Lowercase external string | Text primary key | Text primary key | Value does not change. |
| Agent definition | JSON-safe map | JSON-compatible map column | JSON text mapped by AshSqlite | Round-trip value is equal. |
| Initial state | JSON-safe map | JSON-compatible map column | JSON text mapped by AshSqlite | Round-trip value is equal. |
| Activation | `eager` or `lazy` | String with named check constraint | String with equivalent validation | Public value is the same atom. |
| Agent version | Positive integer | Integer | Integer | Version follows event subject version. |
| Event identity | Generated integer | Existing generated primary key | SQLite integer primary key | Existing Server IDs stay unchanged. |
| Event order | Subject version, then event ID | Named unique composite index | Equivalent unique composite index | Replay order is deterministic. |
| Event mutation | Insert only | No Resource update or destroy action | No Resource update or destroy action | Accepted event history cannot be edited. |
| Subject stream | Contiguous versions | Database identity plus audit | Database identity plus audit | Version 1 is `agent.created`; no version gap exists. |
| Projection parity | Pure event replay | Read-only semantic audit | Read-only semantic audit | Identity, definition, state, activation, enabled state, and version match replay. |
| Timestamps | UTC microseconds | Current timestamp columns | UTC microsecond-compatible values | Public values keep precision. |
| Jido checkpoint | Binary key, value, and write token | Ecto binary columns | Ecto binary columns | Bytes and CAS behavior stay unchanged. |
| Generated IDs | Next event identity | Sequence owns the current column | SQLite integer generator | The next ID is above every existing ID. |

Backups contain Agent definitions and checkpoint bytes.
Desktop backup files and their directories must use owner-only permissions.
Audit output must contain digests and counts, not Agent documents or checkpoint bytes.

### Startup Order

1. Validate the compiled target and runtime target pair.
2. For Desktop, verify the launcher-held product lock and the canonical data root.
3. Start the selected Repo.
4. Check applied migration versions, required tables, columns, indexes, and constraints.
5. Start PubSub, the one `Jidoka.Jido` instance, and the one root topology.
6. Run seed import and Agent loading as a synchronous supervised startup gate.
7. Start the endpoint only after the topology and enabled Agents are ready.

Migrations are not part of this application supervision sequence.
The Server release command runs them before application start.
The Desktop host preparation command runs them before application start.

### Sequencing Strategy

1. Prove both compile targets and both Repo modules before changing persistent behavior.
2. Establish the PostgreSQL snapshot baseline and the SQLite migration chain before moving reads or writes.
3. Move the old schemas to temporary legacy modules. Add the closed Store and plain stored value while those modules provide a comparison oracle.
4. Move reads first. Then move save, start, seed import, and rebuild transactions.
5. Remove persistent Ecto schemas only after public parity and upgrade fixtures pass.
6. Add startup gates and release operations after the selected Repo paths are stable.
7. Complete the two-target matrix, maintenance cutover rehearsal, and recovery checks before release.

### System-Wide Impact

- **Public API:** `lib/jidoka.ex` stays stable. It does not expose the storage target.
- **Web and transports:** `lib/jidoka_web/live/agent_workbench_live.ex` must stop calling `Jidoka.Agents` directly. Both Agent LiveViews must use `Jidoka` and must not pattern-match persistent Ecto or Ash errors.
- **Startup:** `lib/jidoka/application.ex` changes from an asynchronous seed/load Task to a blocking readiness sequence. The internal `Jidoka.Agents.Startup` service can coordinate the Store and Jido but cannot call a Resource or Repo.
- **Jido runtime:** `lib/jidoka/jido.ex` gets the selected Repo at compile time. The one Jido instance and one root topology remain unchanged.
- **Migrations:** Server keeps the current ledger and path. Desktop gets a new path and ledger in its own file.
- **Testing:** Direct Repo assertions become Store or public-contract assertions. Backend-specific tests can inspect the database only inside support modules.
- **Operations:** Release artifacts, migration commands, schema checks, backup rules, and rollback steps become target-specific.

### Risks and Mitigations

| Risk | Effect | Mitigation |
| --- | --- | --- |
| The dual-extension Ash Resource pattern changes | One target does not compile | Make dual-target compilation the first gate. Pin compatible Ash versions. Keep Resource source free of target-specific actions. |
| Ash generation sees existing tables as new | Server migration tries to recreate data | Keep the old migration. Compare independent normalized catalogs before snapshots-only generation. Fail CI on any first-cutover DDL. |
| SQLite write contention changes behavior | Starts or imports fail differently from Server | Use one connection, immediate transactions, a busy timeout, conflict rereads, and concurrency parity tests. |
| Projection rebuild races with writes | Projection becomes stale, incomplete, or deadlocked | Use one ordered PostgreSQL maintenance-lock protocol and one full SQLite immediate transaction. Test barriers at each lock boundary. |
| A second Desktop process opens the file | Users see lock failures or unsafe recovery | Hold one canonical OS lock from preparation through application stop. Test rejection at each lifecycle phase. |
| A live SQLite file is copied | The backup omits WAL state | Use `VACUUM INTO`, validate the separate file, and restore through a staging path while the Repo is stopped. |
| Old and new Server writers overlap | Event version behavior can diverge | Keep both writers out of service together and use a traffic gate for the first Ash release. |
| Jidoka and Jido commits are described as atomic | Recovery behavior is incorrect | Keep the commits separate. Test the failure between them and use enabled projection state for replay. |
| AshSqlite is below the fixed security version | Desktop includes a known issue | Require AshSqlite 0.2.18 or later and resolve against the full locked dependency set. |
| Desktop data is put on a network file system | WAL guarantees do not apply | Require the native host to select a local application-data root. Document the limit and fail known unsupported paths where detection is reliable. |

### Dependencies

- Add Ash in the 3.33-compatible line used by `jidoka_v3`, then resolve the final lock as one set.
- Add AshPostgres in the 2.13-compatible line.
- Add AshSqlite 0.2.19-compatible support. Do not resolve below 0.2.18.
- Keep Ecto SQL because both Ash SQL adapters and `Jido.Persistence.Ecto` require it.
- Keep Postgrex for Server and add the Ecto SQLite driver through AshSqlite for Desktop.

### Deferred Questions

- A later plan can define Desktop-to-Server export, import, conflict resolution, and sync.
- A later plan can decide whether Session and other product domains join `Jidoka.Agents.Domain` or get their own Ash Domains.
- A later Server release can add rolling compatibility after one writer protocol and mixed-version tests exist.

---

## Implementation Units

### U1. Add compile targets, dependencies, and selected Repos

- **Goal:** Make Desktop and Server compile into different storage artifacts before persistent behavior changes.
- **Requirements:** R6-R9, R24.
- **Dependencies:** None.
- **Files:** `mix.exs`, `mix.lock`, `config/config.exs`, `config/dev.exs`, `config/test.exs`, `config/runtime.exs`, `lib/jidoka/data.ex`, `lib/jidoka/data/target.ex`, `lib/jidoka/data/compile_probe.ex`, `lib/jidoka/repo/postgres.ex`, `lib/jidoka/repo/sqlite.ex`, `test/jidoka/data/target_test.exs`, `test/jidoka/runtime_config_test.exs`.
- **Approach:** Add the Ash dependencies. Use `config_target/0` to map `desktop` to AshSqlite and `server` to AshPostgres. Keep `host` as the existing development default that maps to Server/PostgreSQL, but do not allow a production release with an implicit host target. Configure `ecto_repos` with only the selected Repo. Add named Desktop and Server releases. Add a private table-free Resource that contains both extensions and DSL sections. Do not set a shared `MIX_BUILD_PATH`; Mix target paths provide isolation.
- **Test scenarios:** Compile the probe under both targets from clean target build paths. Prove each target selects one data layer and one Repo. Prove the Resource, `ecto_repos`, application child, Jido persistence configuration, and migration operation select the same Repo. Prove production release compilation needs an explicit target. Prove startup rejects each mismatched target/configuration pair before Repo start.
- **Verification:** Both target compile checks succeed before U2 starts. Each release artifact reports one immutable compiled target. No runtime setting changes the selected Repo.

### U2. Define the Ash Domain and baseline both schemas

- **Goal:** Represent the current Jidoka records as shared Ash Resources without changing the Server schema.
- **Requirements:** R1, R2, R10, R18, R25.
- **Dependencies:** U1.
- **Files:** `lib/jidoka/agents/domain.ex`, `lib/jidoka/agents/agent.ex`, `lib/jidoka/agents/agent_event.ex`, `lib/jidoka/agents/legacy/agent.ex`, `lib/jidoka/agents/legacy/agent_event.ex`, `priv/repo/postgres/migrations/20261004180608_create_jidoka_persistence.exs`, `priv/repo/postgres/resource_snapshots/`, `priv/repo/sqlite/migrations/`, `priv/repo/sqlite/resource_snapshots/`, `.formatter.exs`, `test/support/legacy_ecto_schema.ex`, `test/jidoka/data/schema_compatibility_test.exs`.
- **Approach:** Move the current Ecto schemas to temporary legacy modules. Convert the final module names to private Ash Resources. Preserve exact sources, defaults, timestamp types, named constraints, and the composite event identity. Compare normalized catalogs from the legacy migration and a throwaway Ash-generated schema before snapshots are accepted. Keep the existing Server migration unchanged. Generate Server snapshots only after the catalog and legacy round-trip gates pass. Generate a new SQLite chain that includes the pinned Jido migration helper and equivalent Agent tables.
- **Test scenarios:** Migrate empty databases on both targets. Compare columns, types and precision, null rules, defaults, keys, named constraints, indexes and order, event ID sequence ownership, Jido fields, and ledger versions. Prove the legacy database has no catalog or ledger change after baseline generation. Prove maps, activation, booleans, generated event IDs, event uniqueness, timestamps, and Jido binary records round-trip on both stores.
- **Verification:** Fresh migration succeeds for both targets. PostgreSQL retains only migration version `20261004180608` at this stage. The independent catalog comparison and both snapshot drift checks are clean.

### U3. Add the closed Store and move reads

- **Goal:** Keep Ash structures inside persistence and give `Jidoka.Agents` one datastore-neutral read contract.
- **Requirements:** R3-R5, R24.
- **Dependencies:** U2.
- **Files:** `lib/jidoka/agents/store.ex`, `lib/jidoka/agents/stored_agent.ex`, `lib/jidoka/agents/error.ex`, `lib/jidoka/agents.ex`, `lib/jidoka/agents/loader.ex`, `test/jidoka/agents/store_contract_test.exs`, `test/jidoka/agents_test.exs`, `test/jidoka/agents/loader_test.exs`.
- **Approach:** Add one plain stored-Agent value. Add closed Store reads for get, list, and enabled Agents. Convert Resource values and Ash errors inside the Store. Keep `Jidoka.Agents` responsible for the join with Jido topology state. Compare Ash reads with the temporary legacy schema modules before write conversion.
- **Test scenarios:** List and get return the same order, fields, status values, and not-found tag on both targets. Loader sees only enabled Agents in identity order. No caller outside the Store receives an Ash Resource or error.
- **Verification:** The public read contract passes on both targets. A source search shows no Ash or Repo use in the Web layer.

### U4. Move writes, concurrency, import, and rebuild to the Store

- **Goal:** Replace Ecto persistence operations with atomic Ash commands and backend-specific locking.
- **Requirements:** R11-R17, R24.
- **Dependencies:** U3.
- **Files:** `lib/jidoka/agents/store.ex`, `lib/jidoka/agents/store/postgres.ex`, `lib/jidoka/agents/store/sqlite.ex`, `lib/jidoka/agents/projection.ex`, `lib/jidoka/agents/agent.ex`, `lib/jidoka/agents/agent_event.ex`, `lib/jidoka/agents.ex`, `lib/jidoka/seeds.ex`, `test/jidoka/agents/store_contract_test.exs`, `test/jidoka/agents/projection_test.exs`, `test/jidoka/seeds_test.exs`.
- **Approach:** Make projection replay pure. Put save, start, import, and rebuild in one `Ash.transact/3` call over both Resources. Assert that both Resources use the selected Repo and support transactions. Make all PostgreSQL writers take the shared maintenance lock before other locks, and make rebuild take its exclusive form first. Make SQLite use one immediate transaction for each command with the timeout contract from KTD9. Normalize a losing start conflict by rereading and returning success only when the Agent is already enabled. Make seed import one outer transaction with sorted Agent lock order and no nested command transactions.
- **Test scenarios:** Return an error and raise an exception after each database write. Prove complete rollback. Run simultaneous start and import calls. Prove one start event, stable versions, and idempotent success. Use barriers at each PostgreSQL maintenance-lock boundary and race a writer with rebuild. Prove serialization without deadlock or partial projection. Prove an invalid event leaves the prior projection unchanged.
- **Verification:** All atomicity and concurrency cases pass on PostgreSQL and SQLite. `lib/jidoka/agents/projection.ex` contains no direct Repo calls or SQL.

### U5. Preserve the external and startup boundaries

- **Goal:** Make Web and future transport edges use `Jidoka` and make readiness wait for durable state reconciliation.
- **Requirements:** R3-R5, R16, R17, R19.
- **Dependencies:** U4.
- **Files:** `lib/jidoka.ex`, `lib/jidoka/application.ex`, `lib/jidoka/jido.ex`, `lib/jidoka/agents/startup.ex`, `lib/jidoka/data/schema_check.ex`, `lib/jidoka_web/live/agent_live.ex`, `lib/jidoka_web/live/agent_workbench_live.ex`, `test/jidoka/application_test.exs`, `test/jidoka/data/schema_check_test.exs`, `test/jidoka/persistence_test.exs`, `test/jidoka_web/live/agent_live_test.exs`, `test/jidoka_web/live/agent_workbench_live_test.exs`.
- **Approach:** Select the Jido Ecto Repo from the one compile-selected storage specification. Replace the asynchronous startup Task with a synchronous supervised schema, seed, and load gate. Start the endpoint after the gate. Route both LiveViews through `Jidoka`. Let the internal Startup service coordinate the Store and Jido without Resource or Repo access. Remove persistent Ecto changeset handling from the Web layer. Keep the embedded form changeset because it is not a persistent model.
- **Test scenarios:** Prove the endpoint does not become ready when schema check, seed import, or Agent load fails. Prove restart loads enabled Agents and restores Jido checkpoints on both stores. Inject failure after the Agent commit but before the first Jido call, after checkpoint compare-and-swap, and after member addition but before eager activation. Restart from the same database and prove one topology member, no second start event, and a readable checkpoint.
- **Verification:** The one Jido instance and one root topology still start. The public API suite passes on both targets. Web and future transport edges use `Jidoka`. The internal Startup service does not call Ash Resources or Repos.

### U6. Add release migration, schema check, Desktop lock, and recovery operations

- **Goal:** Make both storage targets safe to install, upgrade, back up, and recover without Mix.
- **Requirements:** R9, R18-R23, R26.
- **Dependencies:** U2, U5.
- **Files:** `lib/jidoka/release.ex`, `lib/jidoka/data/migrator.ex`, `lib/jidoka/data/audit.ex`, `lib/jidoka/data/desktop_lock.ex`, `lib/jidoka/data/sqlite_backup.ex`, `rel/overlays/bin/migrate`, `rel/overlays/bin/schema_check`, `rel/overlays/bin/backup`, `README.md`, `docs/operations/storage.md`, `test/jidoka/data/migrator_test.exs`, `test/jidoka/data/audit_test.exs`, `test/jidoka/data/desktop_lock_test.exs`, `test/jidoka/data/sqlite_backup_test.exs`.
- **Approach:** Adapt the release-safe migration and schema-check boundary from `jidoka_v3` to one application and one selected Repo. Package both migration sets but execute only the compiled target set. Reuse the U5 schema check. Make one long-lived Desktop launcher own the canonical OS lock. Use `VACUUM INTO` at a new path and publish only a fully validated backup. Restore through a validated staging file and keep the quarantined database set until readiness passes. Add a redacted evidence manifest and a Server traffic barrier. Document `pg_dump` restore testing, the read-only cutover audit, the traffic-opening sequence, and the rollback boundary.
- **Test scenarios:** Run release migration from zero for both targets. Reject a wrong target path. Reject a second Desktop launch during backup, migration, Repo startup, and normal operation. Interrupt backup and migration. Simulate low space, stale diagnostic metadata, a process crash, and restore failure. Prove the old database and last good backup remain recoverable. Corrupt or mismatch the schema and prove startup stops before the endpoint. Re-run migration and prove idempotency.
- **Verification:** Release commands work without Mix. Desktop backup and staged restore preserve all required data and hold one continuous lock. Server cutover evidence is read-only until limited traffic opens. Rollback follows the tested boundary in KTD11.

### U7. Build the full two-target qualification matrix

- **Goal:** Make backend parity and Server data preservation release gates.
- **Requirements:** R24-R27.
- **Dependencies:** U1-U6.
- **Files:** `test/support/data_case.ex`, `test/support/postgres_case.ex`, `test/support/sqlite_case.ex`, `test/support/pre_ash_fixture.ex`, `test/test_helper.exs`, `test/jidoka/agents/agent_test.exs`, `test/jidoka/agents/projection_test.exs`, `test/jidoka/agents_test.exs`, `test/jidoka/agents/loader_test.exs`, `test/jidoka/seeds_test.exs`, `test/jidoka/persistence_test.exs`, `test/jidoka/topology_test.exs`, `test/jidoka/data/postgres_upgrade_test.exs`, `test/jidoka/data/sqlite_lifecycle_test.exs`, CI workflow files if present or newly added.
- **Approach:** Keep PostgreSQL SQL Sandbox support. Use an isolated temporary SQLite file per synchronous test group and remove its database, WAL, and shared-memory files after the Repo stops. Run the same public and Store contract modules under both Mix targets. Keep backend-only upgrade, lock, backup, and contention tests beside the shared suite. Freeze legacy Ecto test schemas so backward-write compatibility stays testable after runtime scaffolding is removed.
- **Test scenarios:** Cover save without start, save then start, repeated and concurrent start, duplicate create, invalid input, all-or-nothing seed import, list and get ordering, Agent call, rebuild, startup load, the three cross-authority failure points from U5, checkpoint compare-and-swap, and restart recovery. Build the PostgreSQL fixture through the old migration and Ecto write path with both activation values, nested JSON, Unicode, JSON nulls, empty maps, microsecond timestamps, non-trivial event sequences, and binary Jido values with zero bytes. Let Ash save and start an Agent and update a checkpoint. Then prove the prior Ecto path can list, read, start, and append without conversion or ID conflict.
- **Verification:** Both target jobs pass format, compile, migrations, snapshots, tests, and release build. No parity difference remains undocumented.

### U8. Remove migration scaffolding and finalize operator documentation

- **Goal:** Leave one clear Ash design with no obsolete persistent Ecto path or experimental cutover code.
- **Requirements:** R1-R5, R10, R27.
- **Dependencies:** U7.
- **Files:** `lib/jidoka/agents/agent.ex`, `lib/jidoka/agents/agent_event.ex`, `lib/jidoka/agents/projection.ex`, `test/jidoka/agents/agent_test.exs`, `README.md`, `docs/operations/storage.md`.
- **Approach:** Remove the compile-probe Resource after the real Resources provide both target gates. Remove temporary dual-read comparisons, runtime legacy modules, obsolete Ecto changeset helpers, and direct Repo tests. Keep frozen legacy schemas only in test support. Keep Ecto where required by Ash, Jido persistence, SQL migrations, or the embedded UI form. Add the Server no-go table, evidence template, rollback limit, traffic-opening sequence, observation window, Desktop data path, backup limit, and no-sync boundary.
- **Test scenarios:** Search for obsolete runtime schema use and direct edge access. Follow both operator runbooks against disposable databases. Confirm that rollback and restore steps use the qualified artifact and do not depend on uncommitted local files or Mix.
- **Verification:** The final diff contains no abandoned migration path. Documentation matches the tested release commands and target names.

---

## Verification Contract

### Required Commands

Run commands inside `jidoka/`.
Do not set one shared `MIX_BUILD_PATH`; `MIX_TARGET` must keep the build outputs separate.

| Gate | Command | Required result |
| --- | --- | --- |
| Format | `mix format --check-formatted` | No formatting changes. |
| Server compile | `MIX_TARGET=server MIX_ENV=test mix compile --warnings-as-errors` | AshPostgres Resource and Repo compile. |
| Desktop compile | `MIX_TARGET=desktop MIX_ENV=test mix compile --warnings-as-errors` | AshSqlite Resource and Repo compile. |
| Server migration drift | `MIX_TARGET=server mix ash_postgres.generate_migrations --check --domains Jidoka.Agents.Domain,Jidoka.Storage --snapshot-path priv/repo/postgres/resource_snapshots --migration-path priv/repo/postgres/migrations` | No uncommitted migration or snapshot drift. |
| Desktop migration drift | `MIX_TARGET=desktop mix ash_sqlite.generate_migrations --check --domains Jidoka.Agents.Domain,Jidoka.Storage --snapshot-path priv/repo/sqlite/resource_snapshots --migration-path priv/repo/sqlite/migrations` | No uncommitted migration or snapshot drift. |
| Server tests | `MIX_TARGET=server MIX_ENV=test mix test` | Shared, PostgreSQL, upgrade, and release tests pass. |
| Desktop tests | `MIX_TARGET=desktop MIX_ENV=test mix test` | Shared, SQLite, lifecycle, backup, and release tests pass. |
| Server release | `MIX_TARGET=server MIX_ENV=prod mix release jidoka_server` | Server artifact builds with one selected Repo. |
| Desktop release | `MIX_TARGET=desktop MIX_ENV=prod mix release jidoka_desktop` | Desktop artifact builds with one selected Repo. |

Update `mix setup`, `mix test`, and `mix precommit` aliases so they operate on the selected target and do not try to create both databases.
The Desktop suite must run database cases with `async: false`.
Set Ash test execution to avoid hidden asynchronous Resource work in both target suites.

### Behavioral Gates

- Run the same Store contract and public `Jidoka` API contract on both backends.
- Run real concurrent writers for start, seed import, and rebuild tests.
- Inject a failure between each write in a multi-record transaction.
- Compare pre-Ash and post-Ash Server values with stable IDs and deterministic serialized checksums.
- Compare Jido checkpoint bytes before and after the Server cutover fixture.
- Hash JSON maps through one canonical logical form. Hash checkpoint fields from exact stored bytes.
- Stop the Desktop Repo before restore tests. Prove that `VACUUM INTO` includes committed WAL data and that stale sidecars cannot attach to the restored file.
- Prove that a wrong release target fails before Repo or endpoint startup.
- Prove that no test changes the data layer in a running BEAM instance.
- Prove that a writer and rebuild follow the PostgreSQL maintenance-lock order without deadlock.
- Prove that the Ash transaction ends before every Jido reconciliation call.

### Release Qualification

The first Server Ash release requires a maintenance rehearsal against a restored production-like database with the exact candidate artifact.
The evidence manifest must record the artifact version, digest, compiled target, traffic-stop time, proof that old writers stopped, backup identity and isolated restore result, schema fingerprints, migration ledgers, primary-key ordered logical row digests, event continuity, semantic pure-replay digest, exact checkpoint-field digests, readiness, enabled-Agent count, and traffic-open times.
The new node stays outside traffic during the read-only audit.
Production audit must not add test rows or rebuild the production projection.
After the audit passes, open limited normal traffic and verify the first legitimate create and start before full traffic opens.
Observe limited traffic for at least 30 minutes and 100 Agent storage operations.
Any Ash, SQL transaction, uniqueness, deadlock, checkpoint compare-and-swap, topology reconciliation, duplicate start-event, or event-gap error is an immediate no-go.
The p95 time for save, start, get, and list must stay below two times the rehearsal baseline and below the public request timeout.

The first Desktop release requires a fresh install, in-place upgrade fixture, `VACUUM INTO` backup, staged restore, second-process rejection at each lifecycle phase, and restart recovery on the supported local file system.
The Desktop evidence manifest must record the artifact identity, compiled target, canonical data root and lock identity, source integrity, migration ledger, backup path and digest, separate backup validation, pre- and post-migration logical digests, restore drill, readiness, enabled-Agent count, restart result, and second-process rejection.
Desktop qualification permits no `SQLITE_BUSY`, `SQLITE_LOCKED`, lost-lock, integrity, checkpoint-recovery, or Agent-load error.
Evidence must omit credentials, Agent documents, and checkpoint bytes.

Code-only Server rollback is permitted before the first Ash write.
After the first Ash write, it is permitted only when the backward-write fixture passes for the exact old and new artifacts.
Otherwise restore the tested backup and state the loss of writes after its recovery point.

---

## Definition of Done

### Global Completion

- All R-IDs have an implementation and a passing verification gate.
- Both named releases compile from the same source with different fixed Ash data layers.
- Server uses `Jidoka.Repo.Postgres` with AshPostgres. Desktop uses `Jidoka.Repo.Sqlite` with AshSqlite.
- The selected Repo serves `AshJido.Persistence.Adapter` without changing the checkpoint table or byte contract.
- The first Server cutover keeps the existing migration ledger and applies no Jidoka product-table DDL.
- The first Server node passes the read-only audit before traffic and the backward-write fixture before code-only rollback is permitted after an Ash write.
- Both targets preserve atomic Agent event and projection operations.
- Both targets return the same public Agent views and documented error categories.
- The endpoint cannot report ready before schema validation, seed import, and Agent loading complete.
- Server and Desktop migration, traffic-gate, backup, recovery, rollback, and evidence procedures are tested and documented.
- Desktop uses one SQLite Repo connection. Restore requires the application and Repo to be stopped.
- Desktop-to-Server synchronization and live backend switching are absent.
- Obsolete Ecto persistence code, temporary comparison code, and abandoned approaches are removed.

### Unit Completion

| Unit | Done signal |
| --- | --- |
| U1 | Both target builds select and validate exactly one Repo and data layer. |
| U2 | Independent catalog comparison proves that shared Ash Resources match the old Server schema and the new Desktop schema. |
| U3 | All Agent reads use the closed Store and expose no Ash type. |
| U4 | All Agent writes, imports, and rebuilds pass atomicity and concurrency tests on both stores. |
| U5 | Public edges use `Jidoka`, and readiness waits for successful durable-state loading. |
| U6 | Release migration, schema check, validated backup, stopped-Repo staged restore, audit, and cutover operations work without Mix. |
| U7 | The full two-target matrix, PostgreSQL preservation fixture, and backward-write fixture pass. |
| U8 | The final design has no obsolete runtime Ecto path or undocumented no-go, traffic, observation, or rollback step. |

---

## Appendix

### Repository Evidence

- `lib/jidoka/repo/postgres.ex` fixes the current Repo to PostgreSQL.
- `lib/jidoka/agents/projection.ex` owns the current atomic writes, PostgreSQL row lock, and PostgreSQL table locks.
- `priv/repo/postgres/migrations/20261004180608_create_jidoka_persistence.exs` is the current Server schema and migration-history anchor.
- `lib/jidoka/jido.ex` already routes Jido persistence through `Jidoka.Repo.Postgres`.
- `lib/jidoka.ex` already provides the transport-neutral public boundary.
- `../jidoka_v3/docs/decisions/0026-configuration-boundaries.md` separates build environment, deployment target, and settings.
- `../jidoka_v3/apps/jidoka_session/lib/jidoka/session/store.ex` shows the closed Store boundary.
- `../jidoka_v3/apps/jidoka_storage/lib/jidoka/storage/session/resource/session.ex` keeps Ash actions private.
- `../jidoka_v3/apps/jidoka/lib/jidoka/release.ex` and `../jidoka_v3/apps/jidoka_data/lib/jidoka/data/migrator.ex` show release-safe migration and schema-check ownership.

### External Sources

- [Ash Resource](https://ash.hexdocs.pm/Ash.Resource.html)
- [AshPostgres existing database guide](https://ash-postgres.hexdocs.pm/working-with-existing-databases.html)
- [AshPostgres migration tasks](https://ash-postgres.hexdocs.pm/migrations-and-tasks.html)
- [AshSqlite setup guide](https://ash-sqlite.hexdocs.pm/getting-started-with-ash-sqlite.html)
- [AshSqlite transaction guidance](https://ash-sqlite.hexdocs.pm/transactions.html)
- [Elixir compile-time and runtime configuration](https://hexdocs.pm/elixir/config-and-distribution.html)
- [Mix target build paths](https://mix.hexdocs.pm/Mix.Project.html#build_path/1)
- [Mix releases](https://mix.hexdocs.pm/Mix.Tasks.Release.html)
- [SQLite write-ahead logging](https://www.sqlite.org/wal.html)
- [SQLite backup safety](https://www.sqlite.org/howtocorrupt.html#_backup_or_restore_while_a_transaction_is_active)
- [SQLite `VACUUM INTO`](https://sqlite.org/lang_vacuum.html#vacuum_with_an_into_clause)
- [Ecto safe migrations](https://ecto-sql.hexdocs.pm/safe_migrations.html)
- [PostgreSQL `pg_dump`](https://www.postgresql.org/docs/current/app-pgdump.html)
