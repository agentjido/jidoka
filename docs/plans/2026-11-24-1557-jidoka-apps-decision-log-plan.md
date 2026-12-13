---
title: Jidoka.Apps decision log pilot
type: implementation-plan
date: 2026-11-24
last_reviewed: 2026-11-24
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Jidoka.Apps decision log pilot

> Implementation update, 2026-12-13. Use `Jidoka.UI` from `jidoka_ui`.
> Use `Jidoka.UI.SurfaceCatalog` for schemas and capabilities. The links
> below record the original design. See the [migration guide](https://github.com/agentjido/jidoka_ui/blob/9b683654ddd866cb4c8d575aed03ba65ae54b2c0/docs/guides/programmable-ui.md#choose-a-provider).

## Goal Capsule

Use `Jidoka.Apps` to build a decision log from an Agent-generated definition in
a Chat room. The owner can save a decision, ask the Agent to add a field, and
restore the first UI. The app URL, record IDs, and saved values survive these
changes. Five fixed Ash tables support the app on Jidoka's PostgreSQL and SQLite
targets. This plan authorizes documentation only. A future implementer with
write authority starts with U1 and a deterministic fixture.

## Product Contract

### Scope and actors

Use the current single-owner account model. The owner acts from a room they
can access. The builder Agent proposes definitions. A code-defined app Agent
handles Save actions. Two tabs under the same account exercise edit conflicts.
The room shows **Apps** and **Build app**. The first app is **Decision Log**.

The pilot covers one collection, one screen, a paginated list, create and edit,
one optional field addition, and UI restore. Multi-user accounts, external app
API grants, ties between collections, general queries, deletion, destructive
schema changes, and execution of generated code are outside this pilot. Future
choices about those features do not block the pilot.

### Requirements and acceptance

| ID | Required result | Acceptance example |
| --- | --- | --- |
| R1 | The owner can ask an Agent to build the app from the room. | The owner selects **Build app** and asks for a decision log. A valid proposal produces one saved app and a stable link. A retry after a lost response returns the same link. An invalid proposal produces an error and no active app. |
| R2 | The app runs from a saved Jido UI Snapshot and stores its own records. | Open the link. Use the generated form to create and edit a decision. Reopen the app and find the saved data. Opening the app and saving a decision require no model call. |
| R3 | Access and concurrent edits follow Jidoka's rules. | A caller without access cannot open the app or submit a write. Two tabs start from the same record revision. The first save succeeds and the second gets a conflict. |
| R4 | The owner can add an optional field and restore a compatible UI. | Add **Decision owner**, save a value, then restore the first UI and edit the title. Reopen the updated UI after an Agent restart. The app and record IDs, the new title, and the owner value survive. Adding the field leaves the SQL migration ledger unchanged. |

## Planning Contract

### Current system

| Area | Available in the inspected checkout | Work needed |
| --- | --- | --- |
| Chat and Link | Authenticated Chat LiveView, room membership, and the Link façade. The Chat reply worker publishes text. | Add a dedicated build and revise entry point in Chat and browser-local Link operations. [Chat LiveView](../../lib/jidoka_web/live/chat_live.ex) · [Chat replies](../../lib/jidoka/runtime/chat_replies.ex) · [Module boundaries](../architecture/module-boundaries.md) |
| Ash and Jido | Compile-selected Ash storage, versioned map attributes in Settings, one Jido instance, and a structured-output inference client. | Add the `Jidoka.Apps` domain and resources, migrations, public actions, and an app Agent with a stable address. [Storage resource](../../lib/jidoka/storage/resource.ex) · [Settings resource](../../lib/jidoka/settings/setting.ex) · [Jido instance](../../lib/jidoka/jido.ex) · [Inference client](../../lib/jidoka/inference/client.ex) |
| Authoring | The pinned Jido UI Builder validates and freezes one candidate with `Builder.freeze_candidate/2`. Jido UI supports immutable routed Snapshots and a host-supplied persistence adapter. | Define the app proposal format, translate it to a Jido UI candidate, and implement the persistence adapter in Jidoka. [Pinned dependency](../../mix.exs) · [Builder source](https://github.com/agentjido/jido_ui/blob/6cce8e7f6c852e03366a8c7cd39dcdd346e3126b/lib/jido_ui/builder.ex#L136) · [Persistence adapter](https://github.com/agentjido/jido_ui/blob/6cce8e7f6c852e03366a8c7cd39dcdd346e3126b/lib/jido_ui/persistence/adapter.ex) |
| Rendering | Jido UI projects a Definition into a Region and Surface, renders the Surface in LiveView, and routes interactions to trusted Signals. Its Basic catalog has no record list or general form. | Add a Jidoka catalog and component set with a record list and a form that reads field definitions. Add a generic authenticated `/apps/:id` route. [Basic catalog](https://github.com/agentjido/jido_ui/blob/6cce8e7f6c852e03366a8c7cd39dcdd346e3126b/lib/jido_ui/catalog/basic.ex) · [LiveView renderer](https://github.com/agentjido/jido_ui/blob/6cce8e7f6c852e03366a8c7cd39dcdd346e3126b/lib/jido_ui/live_view.ex) |

The inspected source contains the Jido UI dependency and no app integration in
Jidoka. Chat and room entry points are present in the current working tree.
Recheck those paths if they move before implementation.

### Fixed tables and data contract

| Ash resource and table | Stored facts and constraints |
| --- | --- |
| `Jidoka.Apps.App` / `jidoka_apps` | Stable app ID, title, room ID, owner ID, initial request key and input digest, publish revision, and active, last-good, and golden Snapshot IDs. The room and initial request key identify one app. |
| `Jidoka.Apps.Snapshot` / `jidoka_app_snapshots` | Immutable encoded Jido UI Snapshot, digest, and host bindings. Bindings identify the collection schema version, visible and writable fields, and approved actions. Jidoka retains the validated proposal for revision and the publish request key and input digest for replay. Snapshot references resolve within the same app. |
| `Jidoka.Apps.Collection` / `jidoka_app_collections` | Stable collection ID, app ID, string key such as `decisions`, and current write schema ID. The app and collection key are unique. |
| `Jidoka.Apps.CollectionSchema` / `jidoka_app_collection_schemas` | Immutable version and field definitions, types, defaults, and rules. The collection and version are unique. |
| `Jidoka.Apps.Record` / `jidoka_app_records` | Collection ID, stable record ID, schema version, write revision, JSON map, timestamps, create request key, and original input digest. Use a unique create key per collection and an index for stable pagination. |

The initial collection schema has a required text `title`, a `status` enum
with `open` and `decided` and a default of `open`, and an optional `due_date`
that accepts an ISO date. The home screen shows a list and a create/edit form.
The revision adds optional text `owner`, labeled **Decision owner**. That
field has no effect on access. The Agent proposes these values and declares
the form actions, such as `records.create` and `records.update`. Jidoka gets
ownership, room scope, and request identity from trusted context.

### Technical decisions and boundaries

- **KTD1. Keep the repository in `Jidoka.Apps`** (R1–R4, U1). Use the
  existing storage targets and Ash resources with a central validation action.
  Store app and collection identities in SQL columns and dynamic payloads in
  maps. Apply one additive migration per target. Later app definitions and
  schema versions are rows. Resolve string IDs through the saved collection
  and the trusted catalog. Keep Ash resources and errors inside the context.
- **KTD2. Publish through one database transaction** (R1, R4, U1, U3, U4).
  Freeze the candidate before opening the transaction. Save the immutable
  Snapshot and schema, then compare the expected app revision and change the
  active pointers together. Complete initial app creation in the same
  transaction. Seed a code-owned, read-only golden screen for recovery. Use
  the App row as the live authority. Key revision requests within the app.
  A retried request returns the stored
  result for the same key and input. A different input with that key gets a
  conflict. Keep the original input digest independent of later record edits.
- **KTD3. Keep the runtime path deterministic** (R2, R3, U2). Web calls
  browser-local `JidokaLink` operations, which call the public `Jidoka` API.
  `Jidoka.Apps` owns storage and authorization and checks room access through
  Chat's public query. Runtime owns the code-defined app Agent and dispatches
  only approved Signals. Project a bounded page of authorized records into
  the caller's Surface. On Save, route against the server-held Surface and
  pass the actor from the authenticated socket in trusted context. Resolve
  the app, action, collection, and field permissions from the active release
  again before the write. Runtime and Link expose plain results to callers.
  [Module boundary rules](../architecture/module-boundaries.md)
- **KTD4. Check two types of write conflict** (R3, R4, U1, U2, U4). Guard
  publication and record mutations with the app revision at the database
  boundary. Serialize the app revision check and mutation with concurrent
  publication on both targets. Compare the record revision in the same write
  transaction. Use a test with a controlled race to prove both guards. An
  Agent restart or a lost Turn reply cannot reverse a committed SQL write.
  Recover creates by request key and recover a stale edit by reading the
  current record. [Durable result and retry guidance](../solutions/architecture-patterns/bridge-durable-product-operations-to-retained-jido-results.md)
- **KTD5. Restore the UI pointer against the current schema** (R4, U4).
  Allow additive optional fields during the pilot. Read older rows under the
  compatible current schema and merge edits into the existing payload. An old
  form can modify only its declared writable fields, so a field it cannot
  display remains in storage. Check Snapshot compatibility before restore.
  After a restore, the prior active Snapshot is the last-good candidate if
  it still opens. This lets the owner reopen version 2 after testing version
  1. Automatic fallback can display last-good or golden UI read-only. Use a
  successful explicit restore to resume writes.

### Flow through the system

1. **Build.** The owner submits a prompt in Chat. Jidoka gives the configured
   model the supported field types, components, and action IDs. It validates
   the response, translates the screen to a Jido UI candidate, freezes it, and
   publishes it. Check the owner's room access again before publication. Chat
   shows the app link after the commit.
2. **Open.** The generic LiveView requests the app through Link. Jidoka checks
   room access, resolves the active Snapshot, and reads one page through Ash.
   Jido UI projects that data into the Definition and makes a Region with the
   app Agent address and revision. LiveView renders the resulting Surface
   with the Jidoka component set.
3. **Save.** LiveView sends the interaction to the backend, where
   `Jidoka.UI.Interaction.route/3` checks it against the server-held Surface.
   The app Agent receives the trusted Signal. Its Action calls `Jidoka.Apps`
   to check access, validate values, and commit the write. Reload the Surface
   from Ash after success. Preserve form input on validation failure. On a
   conflict, show the current state and let the owner retry.
4. **Revise and restore.** The owner requests an optional field addition.
   The same builder uses the current definition as input. Jidoka publishes a
   new Snapshot and schema version. Restore the previous UI by changing its
   pointer. Keep all decision records in the same collection.

### Implementation units

| Unit | Work and affected surfaces | Dependencies | Completion evidence |
| --- | --- | --- | --- |
| U1. Store and publish | Add `Jidoka.Apps`, its Ash resources and Snapshot adapter, the narrow `Jidoka` API, both migration paths, and release schema checks. Publish a fixture without generation. | None | Public API tests prove atomic publication, schema validation, scoped reads, create replay, and concurrent-write conflicts. A migrated database passes the schema check. R1–R4. |
| U2. Use the saved app | Add Runtime dispatch and the app Agent. Add Link open/save operations, the generic authenticated LiveView, and the host record list and form components. Include loading, empty, field error, conflict, and access states. | U1 supplies the stored app and write contract. | LiveView opens the fixture and saves through its generated form. An unauthorized caller or a foreign record ID fails. Two tabs editing the same row get one save and one conflict. R2, R3. |
| U3. Build from Chat | Add the room action, structured generation through the Inference boundary, proposal translation, one-shot Builder freeze, and Snapshot publication. Use an offline model fixture and a bounded request. | U1 supplies publication. U2 supplies the approved catalog and the openable result. | The offline model fixture produces a working link. Invalid fields or actions return diagnostics. Duplicate submissions return the same link. Run one local browser build with a configured model during implementation. R1. |
| U4. Revise and restore | Add the revise and restore actions. Validate additive schema changes and UI compatibility. Add recovery through fallback and refresh the architecture and product term docs. | U3 supplies authoring. U1 and U2 supply durable state and the serving path. | Add `owner`, save it, restore version 1, edit the title, and reopen version 2 after an Agent restart. The app URL and record ID stay the same, both edits survive, and no new SQL migration runs. R4. |

U1 is the first available unit. The integration order is U1 → U2 → U3 → U4.
Keep the app pilot behind its own authenticated entry points during integration.

### Verification, rollout, and recovery

| Gate | Evidence |
| --- | --- |
| Storage | Use `Jidoka.StorageCase` and public API tests. Check fresh and existing test databases, both target schemas, startup schema validation, and durable record reads after reactivation. Use a controlled publish/save race to prove stale writes fail. [Storage test setup](../../test/support/storage_case.ex) · [Schema check](../../lib/jidoka/release/schema.ex) |
| Product flow | Use the browser-local Link and LiveView tests with an offline candidate. Cover invalid proposals, wrong-app record IDs, stale app and record revisions, duplicate creates, failed publication, and incompatible restore. Run the full build, open, save, revise, and restore flow in local Phoenix with PostgreSQL. |
| Repository | From the Jidoka root, run `mix precommit` for the standard SQLite test path. Run the same storage contract with the explicit Server test target when authorized under the repository's development rules. [Mix targets and aliases](../../mix.exs) · [Development rules](../../AGENTS.md) |

Apply the additive migrations before enabling the pilot path. Include the
tables, constraints, and migration versions in startup and applicable backup
validation. Use isolated test databases for migration and recovery proof. If
an app fails to open after publication, recover through a compatible Snapshot.
If the pilot is withdrawn, remove its entry points and keep the tables with
their saved data. Any production rollout or removal of persisted data is a
separate decision.

### Definition of done

R1–R4 pass through the normal Chat and app entry points. The automated storage
contract applies to both targets. Reopening the app after a restart produces
the current definition and data from storage. The conflict, replay, and
fallback tests prove the expected recovery behavior. The architecture docs
record the `Jidoka.Apps` boundary and the fixed table contract.

## Handoff

Implement this Markdown plan in dependency order when authorized. Start with
U1 and the deterministic Decision Log fixture. Preserve the Product Contract
and technical decisions, run the verification gates, and record implementation
progress separately. This planning pass recorded only this Markdown file.
