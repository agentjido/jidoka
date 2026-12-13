---
title: Actor Activity Domain - Plan
type: feat
date: 2026-10-06
deepened: 2026-10-06
artifact_contract: ce-unified-plan/v1
artifact_readiness: implementation-ready
product_contract_source: ce-plan-bootstrap
execution: code
---

# Actor Activity Domain - Plan

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Add a Jidoka-owned Actor Activity journal, durable Turn and Trace projections, Broadway projection pipelines, and a separate live model-output path. Keep Jido as the execution authority.
- **Authority order:** This plan, the Jidoka AGENTS.md rules, docs/solutions/architecture-patterns/separate-durable-actor-definitions-from-runtime-lifecycle.md, current Jidoka Actor Store patterns, and the public contracts of the selected V3 Jido packages.
- **Execution profile:** Deep feature work in the jidoka repository. The work has Server and Desktop storage profiles. Jido capability changes are external dependencies and are not implementation units in this plan.
- **Stop conditions:** Stop if an implementation puts Activity code in an Actor definition. Stop if Jidoka becomes the authority for Jido execution or checkpoint state. Stop if telemetry is treated as a complete durable source. Stop if an adapter infers correlation from timestamps, PIDs, or event proximity. Stop if a notification is sent before its projection transaction commits. Stop if a poison fact is skipped.
- **Tail ownership:** Implementation owns all Jidoka Activity code, Ash resources, migrations, snapshots, Broadway workers, PubSub integration, public context APIs, Phoenix transports, operations documents, tests, and benchmarks. It does not own a Jido source change, an external broker, Oban, Activity retention, or a full operator UI.

## Product Contract

### Summary

Jidoka will store immutable semantic facts about Actor execution. These facts will be the source of truth for Jidoka Activity views. They will not replace Jido Signals, Turns, state, checkpoints, or execution results.

Broadway will read committed facts and build Ash read models. It will never observe Jido directly. A separate low-latency path will carry temporary model output and progress frames through Phoenix PubSub, Channels, and SSE.

The first delivery will build Turn and Trace views. A later delivery in this plan will add Session, Thread, and Thread Entry views from the same journal and projection contracts.

### Problem Frame

Jidoka can execute Actors, but it has no durable product history for execution. Jido telemetry exposes useful Turn and trace metadata. Jido Action, Flow, and AI stream boundaries also expose useful events. These sources do not form one durable, correlated Activity record today.

Telemetry is best effort. Broadway is not a durable queue. Phoenix PubSub is not a replay source. PostgreSQL and SQLite also have different writer and claim behavior. A production design must state where facts become durable, how projections recover, and how a client reconciles temporary output with committed output.

### Actors

- A1. **Jidoka client:** Starts an Actor Turn and receives an Activity execution reference.
- A2. **Streaming client:** Reads temporary model output and later reconciles it with a durable Turn.
- A3. **Agent caller:** Reads the same compact Turn and Trace views as a human client.
- A4. **Server operator:** Monitors PostgreSQL journal, projection, lease, replay, and live-stream health.
- A5. **Desktop operator:** Uses the same Activity contracts with one SQLite writer.
- A6. **Projection worker:** Reads committed facts and builds one generation of an Ash read model.
- A7. **Jido runtime:** Owns Signals, Turns, Actions, Flows, execution results, state, and checkpoints.

### Requirements

#### Authority and integration

- R1. Jido must remain the authority for execution, Signals, Turns, Actions, Flows, state, and checkpoints.
- R2. Jidoka Activity must be a separate event-source subsystem from the Actor definition event stream.
- R3. Actor definitions and normal Jido Actors must not know about Activity, Ash, Broadway, Phoenix, the journal, or client streaming.
- R4. Jidoka must observe only public Jido runtime, Turn, Action, Flow, telemetry, and AI stream boundaries through Jidoka-owned adapters.
- R5. Activity capture must not change Actor event count, Actor stream version, Actor definition version, or Jido checkpoint state.
- R6. Activity facts must record the exact Actor definition version and stable Jidoka Action identity that applied when dispatch started.
- R7. Activity must keep the public Activity Turn ID separate from the Jido runtime Turn ID.
- R8. A production release must report complete, partial, or unavailable observation coverage. It must not report complete coverage when a required Jido contract is absent.
- R9. The first implementation must support top-level Jidoka dispatch without claiming complete coverage for Turns that start outside the Jidoka boundary.
- R10. No implementation may infer a missing Turn, Action, Flow, AI, or trace correlation from time, process identity, module name, or adjacent event order.

#### Journal and fact contract

- R11. The immutable Activity Fact journal must be the source of truth for every Activity projection.
- R12. The journal must store versioned semantic facts. It must not store raw telemetry maps, raw provider payloads, hidden reasoning, or raw token deltas.
- R13. Every fact must have a scoped idempotency key, a versioned canonical-content digest, an explicit fact type, and a schema version.
- R14. An exact retry must return the stored fact. The same idempotency key with different canonical content must return a stable conflict.
- R15. Every committed fact must have one database-assigned journal position that is safe as a catch-up cursor.
- R16. Journal positions may have holes. A hole in journal positions must never block a projection.
- R17. Each ordered semantic stream must have an explicit stream key and contiguous stream sequence. A missing required stream sequence must block that stream.
- R18. Occurrence time and insertion time are descriptive data only. No correctness rule may use a timestamp as order.
- R19. A fact that belongs to more than one projection must carry the required correlation IDs and partition values for each projection.

#### Turn and Trace projections

- R20. Broadway must read only committed Activity facts and must build Ash read models after append.
- R21. Projection rows and their durable checkpoint must commit in one database transaction.
- R22. A projection notification must be sent only after that transaction commits.
- R23. Projection notification delivery is best effort. A notification failure must not roll back or retry a committed projection transaction.
- R24. A duplicate fact delivery must be a projection no-op with the same public result.
- R25. A stream sequence gap, invalid transition, digest conflict, or unknown fact version must stop the affected partition. It must not advance the checkpoint.
- R26. One failed partition must not stop other partitions.
- R27. Turn views must keep execution state, commit state, and settlement state as separate values.
- R28. Turn views must represent requested, admitted, running, succeeded, failed, cancelled, timed out, rejected, and indeterminate execution states.
- R29. Trace views must group correlated Turns without using timestamps as causal order.

#### Live output and client reconciliation

- R30. Temporary model output and progress frames must use a separate low-latency path. They must not enter the Activity Fact journal as raw deltas.
- R31. Every live frame must carry the Activity Turn ID, output ID, correlation ID, request ID, run ID, source event ID, source sequence, and observer epoch when those values apply.
- R32. The live path must insert a frame into its bounded buffer before it broadcasts the frame.
- R33. A subscription must subscribe first, then read the durable snapshot and temporary buffer, and then process queued messages.
- R34. Exact duplicate live frames must be ignored. A duplicate sequence with different content must close that output with a gap or corruption marker.
- R35. A reconnect must receive buffered frames after its cursor or an explicit gap marker and a durable snapshot.
- R36. A durable terminal output fact must carry the same output ID and run ID as temporary frames. It must also carry the final source sequence and content digest.
- R37. A client must replace temporary content with the durable terminal view. A durable failure or indeterminate state must replace temporary success indicators.

#### Public APIs, storage, and operations

- R38. Jidoka must expose transport-neutral Activity APIs for execution references, Turn and Trace queries, waiting, subscription setup, projection health, and controlled replay.
- R39. Turn and Trace list APIs must use bounded, versioned keyset cursors and stable snapshot boundaries.
- R40. An immediate read must return projection_pending when the journal has the requested Turn but the active projection does not yet contain it.
- R41. Every Activity query response must include the active projection generation, relevant durable position, journal head, and freshness state.
- R42. Server and Desktop builds must expose the same fact, view, cursor, and error contracts.
- R43. The Server profile must use stable database partitions, short batched transactions, durable leases, and fencing tokens.
- R44. The Desktop profile must use one logical partition, one projection writer, small batches, and bounded busy backoff.
- R45. PostgreSQL and SQLite must apply equivalent identities, constraints, projection invariants, and replay results.
- R46. System health must report adapter coverage, journal head, projection lag, leases, retries, blocked partitions, replay state, live-buffer gaps, and storage profile.
- R47. Health, telemetry, and notifications must not contain prompts, output text, tool arguments, tool results, Actor state, or credentials.
- R48. Server Activity transports must fail closed until a configured access policy authorizes the principal and Actor scope.
- R49. Desktop Activity transports may use the existing local application boundary, but they must still apply content policy and bounded output rules.

#### Later Session and Thread projections

- R50. Session, Thread, and Thread Entry resources must be downstream Activity projections of Jido-owned values.
- R51. A Session projection must preserve the Jido Session ID, revision, status, and related Activity references.
- R52. A Thread projection must preserve the Jido Thread ID and revision. It must not become the source of conversation state.
- R53. A Thread Entry projection must preserve the Jido entry ID, entry sequence, kind, content-policy result, and stable Activity references.

### Key Flows

- F1. **Start an Activity-aware Actor Turn**
  - **Trigger:** A1 submits an Actor call with a client idempotency key.
  - **Steps:** Jidoka resolves the Stored and Derived Actor views. It creates an Activity Turn ID, explicit Signal ID, correlation values, and an execution reference. It appends turn.requested before dispatch. It then calls Jido through Jidoka.Runtime.
  - **Outcome:** The caller can query or subscribe with the Activity Turn ID. A retry returns the same reference and does not start a second dispatch.
  - **Covered by:** R1-R10, R13-R18, R38-R41.

- F2. **Capture a completed Turn**
  - **Trigger:** Jido admits, commits, settles, rejects, fails, cancels, or times out a Turn.
  - **Steps:** A Jidoka adapter maps the public Jido contract to allowlisted facts. It preserves runtime Turn, trace, Signal, causation, Action, Flow, and output identities. The Store appends exact new facts or accepts exact retries.
  - **Outcome:** The journal has normalized semantic evidence. Missing evidence stays visible as partial coverage or an indeterminate Turn.
  - **Covered by:** R4, R7-R19, R27-R29.

- F3. **Project Turn and Trace views**
  - **Trigger:** A Broadway producer has demand and a projection checkpoint has eligible facts.
  - **Steps:** The producer claims one bucket. It emits one ordered batch. The batch transaction applies reducers and advances the fenced checkpoint. After commit, the batch handler sends compact notifications and returns successful messages for acknowledgement.
  - **Outcome:** Read models and checkpoints agree. A crash can cause a duplicate delivery, but it cannot lose or skip a fact.
  - **Covered by:** R20-R29, R43-R45.

- F4. **Stream model output without a missed-event window**
  - **Trigger:** A2 subscribes with a Turn ID, output ID, durable position, and last live sequence.
  - **Steps:** The subscription service subscribes to PubSub first. It reads the active Turn snapshot and the live buffer. It returns the buffer floor and live high-water mark. Queued broadcasts can duplicate buffered frames and are deduplicated by identity and sequence.
  - **Outcome:** The client gets all retained frames or an explicit gap. It never treats a missing buffer as empty output.
  - **Covered by:** R30-R37.

- F5. **Reconcile temporary output with a durable result**
  - **Trigger:** The Turn projector commits a terminal output.
  - **Steps:** The post-commit notifier sends the Turn ID, output ID, terminal sequence, digest, generation, and journal position. The client reloads the durable Turn. It removes temporary frames through the terminal sequence.
  - **Outcome:** The durable view replaces temporary content and status.
  - **Covered by:** R22-R24, R35-R37.

- F6. **Recover after a process or node restart**
  - **Trigger:** An observer, producer, projector, or Jidoka node restarts.
  - **Steps:** The critical adapter attaches before Jido starts. Projection workers reclaim expired leases and read after durable checkpoints. A recovery worker inspects open Turns from earlier observer epochs. It appends stronger Jido evidence when available or an indeterminate observation result when no stronger evidence exists.
  - **Outcome:** Projection work resumes without a broker. No open Turn is silently reported as successful.
  - **Covered by:** R8-R10, R20-R29, R41-R46.

- F7. **Rebuild a projection**
  - **Trigger:** A4 or A5 starts a controlled projection run.
  - **Steps:** Jidoka records a source cutoff and builds an inactive generation in bounded batches. It fences old candidate workers, catches the candidate up to a final cutoff, validates every bucket, and switches the active generation in one short transaction.
  - **Outcome:** Readers use one complete generation. A failed or cancelled run leaves the old generation active.
  - **Covered by:** R20-R26, R39-R46.

- F8. **Add Session and Thread read models**
  - **Trigger:** Turn and Trace acceptance and load gates pass.
  - **Steps:** Jidoka enables later projectors that consume versioned Session and Thread facts. The projectors preserve Jido IDs and revisions and use the same lease, checkpoint, replay, and generation contracts.
  - **Outcome:** Session, Thread, and Thread Entry views become queryable without changing their Jido ownership.
  - **Covered by:** R50-R53.

### Acceptance Examples

- AE1. **Activity does not change Actor history**
  - **Given:** An Actor has one definition event and fixed Actor versions.
  - **When:** it completes several Turns and Activity replays them.
  - **Then:** the Actor event count and both Actor versions are unchanged.

- AE2. **Exact duplicate append**
  - **Given:** one fact is committed.
  - **When:** the same scoped idempotency key and canonical content arrive again.
  - **Then:** append returns the existing fact and does not allocate a new journal or stream position.

- AE3. **Conflicting duplicate append**
  - **Given:** one idempotency key is committed.
  - **When:** the same key arrives with different canonical content.
  - **Then:** append returns activity_fact_conflict and does not change the journal.

- AE4. **Commit-order-safe cursor**
  - **Given:** append A owns the journal counter and has not committed.
  - **When:** append B tries to allocate the next position.
  - **Then:** B cannot commit first and become visible above A.

- AE5. **Projection commit before acknowledgement**
  - **Given:** a Turn batch commits and the worker stops before Broadway acknowledgement.
  - **When:** the lease expires and the batch is delivered again.
  - **Then:** the reducer is a no-op, the checkpoint stays correct, and the public Turn is unchanged.

- AE6. **Poison fact**
  - **Given:** one bucket contains valid fact N, invalid fact N+1, and valid fact N+2.
  - **When:** the projector reaches N+1.
  - **Then:** the bucket stops at N, records retry and block state, and never applies N+2.

- AE7. **Stale lease owner**
  - **Given:** worker A holds a bucket and stops past lease expiry.
  - **When:** worker B claims and commits that bucket before A resumes.
  - **Then:** A fails its fencing-token check and all of A's projection writes roll back.

- AE8. **Post-commit notification loss**
  - **Given:** a Turn projection and checkpoint commit.
  - **When:** PubSub broadcast fails or the node stops before broadcast.
  - **Then:** Broadway acknowledges the committed work, health records the delivery failure, and a client recovers from a snapshot.

- AE9. **Subscribe during output**
  - **Given:** an output bridge is producing frames.
  - **When:** a client subscribes while a snapshot and buffer read is in progress.
  - **Then:** the client receives each retained sequence at least once and removes duplicates.

- AE10. **Reconnect after buffer loss**
  - **Given:** a client has live sequence 40 and the server restarts.
  - **When:** it reconnects in a new observer epoch.
  - **Then:** the server sends a gap marker and a durable snapshot. It does not send an empty-output result.

- AE11. **Post-commit Turn failure**
  - **Given:** Jido commits Actor state and later settlement work fails.
  - **When:** Activity projects the ordered evidence.
  - **Then:** commit state is committed, settlement state is failed, and execution state shows the final failure.

- AE12. **Admission rejection**
  - **Given:** a requested execution has an Activity Turn ID.
  - **When:** Jido rejects it before it creates a runtime Turn.
  - **Then:** the Turn is queryable as rejected and runtime_turn_id is absent.

- AE13. **Generation switch**
  - **Given:** generation 1 is active and generation 2 is rebuilding.
  - **When:** facts arrive before, during, and after the final cutoff.
  - **Then:** a request reads only generation 1 or only generation 2. It never combines rows from both.

- AE14. **Server transport without policy**
  - **Given:** a Server build has no configured Activity access policy.
  - **When:** a client calls JSON, Channel, or SSE Activity transport.
  - **Then:** the transport fails closed and no Activity content leaves the process.

### Success Criteria

- Activity facts are immutable, idempotent, versioned, and ordered without timestamp inference.
- Turn and Trace projections recover after duplicate delivery, process loss, node loss, and forced shutdown.
- Projection rows and checkpoints never disagree after a committed batch.
- A poison fact blocks only its partition and stays visible to health and operator APIs.
- Temporary output has no silent reconnect gap and never becomes the durable source of truth.
- Server and Desktop return the same Activity views from the same fact fixtures.
- System health shows observation coverage and projection freshness without sensitive content.
- Full Turn and Trace load gates pass before Session and Thread projection work starts.

### Scope Boundaries

**Now**

- Activity Fact journal and append contract.
- Turn and Trace projections.
- Broadway producer, acknowledgement, checkpoint, lease, retry, and replay contracts.
- Activity-aware execution references.
- Temporary AI output and progress streaming.
- Transport-neutral query, wait, subscribe, replay, and health APIs.
- Phoenix JSON, Channel, and SSE adapters with a fail-closed Server policy.
- PostgreSQL Server and SQLite Desktop storage profiles.
- Operations documentation and load tests.

**Later in this plan**

- Session projection.
- Thread projection.
- Thread Entry projection.
- Extended load tests for the later projectors.

**Deferred**

- Retention, archival, and journal compaction.
- Search across output content.
- A replay, unblock, or lease-control operator UI.
- Multi-region projection ownership.
- Deletion of old projection generations after a rollback period.
- An agent tool or MCP wrapper over Activity APIs.
- A product-wide tenant and identity system. Server transports stay disabled until a policy supplies this boundary.

**Not supported**

- Raw telemetry or token persistence.
- Automatic dispatch replay after an uncertain crash.
- Correlation by timestamp, PID, module name, or event proximity.
- Direct Actor writes to Activity.
- Activity writes from Actor Actions or Plugins.
- Direct client access to Ash Resources.
- Oban, Kafka, RabbitMQ, or another external broker.
- PubSub as a durable queue or replay source.
- Activity ownership of Jido checkpoints or execution state.

### Dependencies

The implementation has one external production dependency. The selected Jido V3 packages must expose these public capabilities:

- A loss-aware Turn observation or result-inspection contract with stable event identity, per-Turn source sequence, runtime Turn ID, source Signal ID, trace and causation IDs, commit evidence, settlement evidence, and terminal outcome.
- Action and Flow observation metadata that carries stable execution identity and a correlation value that Jidoka can join to an Activity Turn without inference.
- An AI request and stream boundary that accepts or preserves Jidoka correlation values and stable request, run, output, event, and sequence identities.
- A documented contract for observation gaps, replay or inspection, and version compatibility.

These capabilities are production gates. This plan does not propose a Jido file change. Jidoka must verify the capabilities with contract tests and report partial coverage when a development build uses an older dependency.

## Planning Contract

### Repository Findings

- Jidoka already uses the context-to-Store-to-private-Ash pattern in lib/jidoka/actors.ex and lib/jidoka/actors/store.ex. Activity must use the same boundary.
- Jidoka.Resource selects AshPostgres or AshSqlite at compile time. Each Activity Resource must define both data-layer sections.
- The Actor Store is useful event-source prior art. Its low-rate writer and full projection replacement are not suitable for Activity throughput.
- Jidoka.Runtime is the only module that may call Jido.Topology.Runtime or Jido.AgentServer. Activity-aware dispatch must preserve this rule.
- Jidoka.Actors.call/4 currently loses exact Stored Actor version data before it reaches Jidoka.Runtime. The Activity execution envelope must be created before that loss.
- The current Signal construction does not assign all required Activity correlation values. Process-local metadata is unsafe because Runtime dispatch uses another process.
- Jidoka has no current Jido telemetry attachment, Action or Flow adapter, AI stream bridge, Broadway dependency, Channel, SSE endpoint, or Activity API.
- Jidoka.Application uses rest_for_one. A critical observer must start after Repo and PubSub but before Jido. Projection workers must restart independently after Jido.
- PostgreSQL can use row claims and parallel projection batches. SQLite uses pool_size 1 and immediate write transactions.
- Release schema, audit, backup, and test support list current tables and columns. Every Activity table must enter those contracts.
- Normal System health uses a full Actor replay digest. Normal Activity health must use journal and checkpoint evidence. A full Activity replay belongs to an explicit audit or rebuild.

### System Boundaries

The data flow is:

    Jidoka execution boundary
      -> Jidoka observation adapters
      -> immutable Activity Fact journal
      -> Broadway database producer
      -> Ash projection transaction and checkpoint
      -> post-commit projection notification
      -> public Activity query APIs

The live data flow is separate:

    Jido AI stream
      -> Jidoka output bridge
      -> bounded temporary buffer
      -> Phoenix PubSub
      -> Channel or SSE client
      -> durable Turn reconciliation

The authority rules are:

- Actor events own Actor definition and durable deployment intent.
- Jido owns execution and checkpoints.
- Activity Facts own Jidoka execution-history evidence.
- Activity projections are rebuildable views.
- Temporary live frames are disposable delivery data.
- Phoenix notifications are hints that cause a snapshot or catch-up read.

### Jido Integration Plan

Jidoka will use three adapter classes:

1. **Dispatch adapter**
   - Runs inside Jidoka.Actors before Jidoka.Runtime.call/3.
   - Captures Actor ID, Actor stream version as context, exact definition version, stable Action identity, Signal ID, Activity Turn ID, correlation ID, and trace seed.
   - Appends turn.requested before dispatch.
   - Stops dispatch if this first append fails.
   - Preserves the existing Jidoka.Runtime ownership of the Jido call.

2. **Runtime observation adapter**
   - Attaches to versioned public Jido observation events before Jido starts.
   - Maps only allowlisted semantic fields.
   - Never writes a raw telemetry map.
   - Uses the Jido source event ID and sequence for loss detection.
   - Treats current best-effort telemetry as enrichment only.

3. **Action, Flow, and AI adapters**
   - Preserve public execution, node, request, run, output, event, and source-sequence identities.
   - Join only through explicit correlation values.
   - Route AI deltas to the temporary output bridge.
   - Append only semantic Action, Flow, and terminal output facts.

The adapter coverage service will publish one of complete, partial, or unavailable. Release configuration will require complete coverage. Development can select partial mode for dependency work, but health will be unhealthy and tests must not claim complete Activity.

An observer epoch will identify each ingest-supervisor lifetime. Recovery will inspect open Turns from older epochs. Absence of an event is not failure evidence. Recovery may append turn.indeterminate only after the public Jido inspection contract cannot provide stronger evidence.

### Key Technical Decisions

- KTD1. **Keep Activity separate from Actor history.** (session-settled: user-directed — chosen over adding execution events to the Actor stream: Actor events own definition and deployment intent.) Create a new Activity context, domain, Store, tables, and replay system. Governs R1-R5.

- KTD2. **Use a Jidoka Activity Turn ID before Jido admission.** The Activity Turn ID is the public locator and client correlation value. Store the later Jido runtime Turn ID separately. This makes rejection and pre-admission streaming queryable. Governs R7, R27-R31, R38-R41.

- KTD3. **Require explicit Jido observation capabilities.** (session-settled: user-directed — chosen over treating telemetry as a durable audit: Jido documents telemetry as best effort.) Use current telemetry for enrichment until the loss-aware public dependency is present. Fail the production coverage gate without it. Governs R4, R8-R10.

- KTD4. **Append requested intent before dispatch.** A failed first append stops dispatch. A crash after append and before dispatch yields an indeterminate Turn and does not trigger automatic redispatch. This gives at-most-once Jidoka dispatch under uncertainty. Governs R13-R18, R27-R28.

- KTD5. **Use a transactional journal counter row.** Lock one JournalHead row, allocate positions, insert new facts, and commit before the next allocator proceeds. Do not use a PostgreSQL identity or sequence alone as the catch-up cursor. Governs R15-R18.

- KTD6. **Canonicalize before persistence.** Hash one versioned application canonical form. Include stable envelope identity, schema version, stream identity, correlation fields, partition fields, occurred-at value, and payload. Exclude database position, insertion time, and generated retry data. Use deterministic JSON number and key rules. Preserve missing versus null. Governs R13-R14.

- KTD7. **Use one primary semantic stream per fact.** Every fact has a non-null stream kind, stream key, and stream sequence. Turn-related Action, Flow, and output facts use the Activity Turn stream. Later Session and Thread facts use their Jido-owned source stream. Lock stream heads in sorted order for a batch. Journal holes are valid. Stream holes are blocking. Governs R16-R19, R25.

- KTD8. **Make database checkpoints the durable Broadway source.** (session-settled: user-directed — chosen over Oban or an external broker: Activity facts and checkpoints already provide durable work state.) Broadway holds no authoritative lease, cursor, retry, or replay state. Governs R20-R26, R43-R45.

- KTD9. **Use separate Broadway topologies by projection.** Start Turn and Trace topologies first. Add Session and Thread topologies later. Each topology has independent generations, buckets, checkpoints, lag, and failure state. Governs R20-R29, R50-R53.

- KTD10. **Use fenced checkpoint leases.** A claim stores owner, expiry, and a new fencing token. The projection transaction locks the checkpoint and verifies the owner, token, generation, and prior cursor before any write can commit. Governs R21, R24-R26, R43-R45.

- KTD11. **Allow one in-flight batch per bucket.** The custom producer retains unsatisfied demand. It claims no more work than demand permits. It does not emit the next bucket batch before the prior acknowledgement result. Governs R20-R26.

- KTD12. **Keep retry in the durable source.** Broadway has no built-in work retry. A failed acknowledgement leaves the cursor unchanged and stores attempt count, next_retry_at, error class, and block state under the fencing token. Governs R24-R26.

- KTD13. **Publish after commit as a best-effort hint.** A notification outbox is not required because clients reconcile from the durable snapshot and PubSub is not a delivery authority. A publish failure increments health and telemetry data but does not fail or repeat committed projection work. Governs R22-R23, R33-R37.

- KTD14. **Use a separate temporary output path.** (session-settled: user-directed — chosen over journaling tokens: durable Activity stores semantic facts only.) Store frames in a bounded in-memory buffer and broadcast them after insertion. The terminal semantic output enters the journal. Governs R12, R30-R37.

- KTD15. **Subscribe before snapshot.** The shared subscription service registers PubSub delivery before it reads the active projection and live buffer. Duplicate delivery is accepted and removed by stable IDs and sequence. Governs R32-R35.

- KTD16. **Use generation-based replay.** Build a shadow generation, catch it up through a fenced final cutoff, validate all buckets, and switch one active ProjectionHead pointer. Reads resolve that pointer once per request. Governs R39-R46.

- KTD17. **Use distinct storage profiles.** (session-settled: user-directed — chosen over one concurrency setting: PostgreSQL supports parallel row claims while SQLite has one writer.) Server uses fixed stable buckets and bounded parallel batches. Desktop uses one bucket and one writer. Governs R42-R45.

- KTD18. **Gate Server transports on an access policy.** There is no current authentication boundary. JSON, Channel, and SSE handlers will fail closed until a configured policy authorizes a principal and Actor scope. Governs R47-R49.

- KTD19. **Deliver Turn and Trace before Session and Thread.** (session-settled: user-directed — chosen over enabling all projections together: Turn and Trace prove the journal, recovery, and streaming contracts first.) Later projectors reuse the accepted infrastructure. Governs R20-R29, R50-R53.

- KTD20. **Keep Jido changes outside this plan.** (session-settled: user-directed — chosen over a coordinated cross-repository implementation: this plan owns only active jidoka.) List Jido observation and correlation capabilities as dependency gates. Do not add Jido files to an implementation unit. Governs R1, R4, R8-R10.

### Event and Stream Contracts

#### Activity Fact envelope

ActivityFact will contain these field groups:

| Group | Fields and rules |
| --- | --- |
| Identity | fact_id, scoped idempotency_key, canonical_digest, fact_type, schema_version |
| Journal | journal_position, inserted_at, observer_epoch |
| Source | source_system, source_contract, source_version, source_event_id, source_seq, occurred_at |
| Actor | actor_id, actor_stream_version as context, actor_definition_version, action_id, executable_kind |
| Stream | stream_kind, stream_key, stream_seq |
| Turn | activity_turn_id, runtime_turn_id, source_signal_id, signal_type |
| Trace | trace_id, span_id, parent_span_id, causation_id, cause_turn_id |
| AI output | output_id, request_id, run_id, llm_call_id, tool_call_id |
| Routing | partition_algorithm_version, turn_partition, trace_partition, later session_partition and thread_partition |
| Content | allowlisted payload, redaction flags, truncation flags, metadata |

All persisted maps must be JSON-safe. Content policy runs before canonicalization and append. Fact identity and ordering fields are immutable.

#### Initial semantic fact catalog

The first catalog will include:

- turn.requested.v1
- turn.admitted.v1
- turn.running.v1
- turn.committed.v1
- turn.settled.v1
- turn.rejected.v1
- turn.failed.v1
- turn.cancelled.v1
- turn.timed_out.v1
- turn.indeterminate.v1
- action.started.v1
- action.completed.v1
- action.failed.v1
- flow.started.v1
- flow.completed.v1
- flow.failed.v1
- output.started.v1
- output.completed.v1
- output.failed.v1
- output.cancelled.v1

Later catalog additions will include session.snapshot.v1, thread.snapshot.v1, and thread.entry_appended.v1.

Each fact type owns a field allowlist and transition rules. An unknown version is a projection error. A new payload version requires a new reducer clause and fixtures before an adapter can emit it.

#### Execution reference

The public execution reference is JSON-safe. It contains:

- activity_turn_id
- actor_id
- actor_definition_version
- stable action_id
- client idempotency key
- source_signal_id
- correlation_id
- trace_id when established
- runtime_turn_id when later known
- requested journal position
- created_at

The client idempotency scope is principal or transport scope plus Actor ID plus caller key. An exact retry returns this reference. A conflicting retry returns execution_idempotency_conflict.

#### Turn state model

TurnProjection keeps these independent states:

- execution_state: requested, admitted, running, succeeded, failed, cancelled, timed_out, rejected, or indeterminate
- commit_state: not_committed, committed, or unknown
- settlement_state: pending, settled, failed, or unknown

The reducer also stores evidence_rank. Exact Jido outcome or inspection evidence outranks direct synchronous return evidence. Direct return evidence outranks best-effort observation. Indeterminate recovery evidence has the lowest rank. A later stronger fact may resolve indeterminate state. It may not erase the original fact.

#### Live frame contract

LiveFrame is a temporary plain value. It contains:

- observer_epoch
- activity_turn_id and runtime_turn_id when known
- output_id, correlation_id, request_id, run_id, and source_event_id
- source_seq
- kind
- public payload
- content digest
- occurred_at

The buffer identity is output_id plus run_id plus source_seq. The same identity and digest is a duplicate. The same identity with a different digest is corruption.

### Ash Resources and Actions

All Resources use Jidoka.Resource and Jidoka.Activity.Domain. All Repo and Ash errors stop at Jidoka.Activity.Store.

| Resource | Durable role | Main identities | Allowed action classes |
| --- | --- | --- | --- |
| JournalHead | Mutable internal position allocator and storage-profile guard | singleton journal name | internal read, lock, advance |
| ActivityStreamHead | Mutable sequence allocator for one semantic stream | stream kind plus stream key | internal read, lock, advance |
| ActivityFact | Immutable journal row | fact_id; scoped idempotency key; stream kind plus stream key plus stream sequence | internal create and read only |
| ProjectionHead | Active-generation pointer per projection | projection name | internal read and guarded switch |
| ProjectionRun | One bootstrap, replay, rebuild, or repair run | run_id; projection plus generation | internal create, read, transition, cancel |
| ProjectionCheckpoint | Lease, fence, cursor, retry, and block state for one bucket | projection, generation, bucket kind, non-null bucket value | internal seed, claim, renew, advance, fail, block, resume |
| TurnProjection | Rebuildable Turn read model | generation plus activity_turn_id; optional unique runtime_turn_id | projector upsert, generation delete, public read through Store |
| TraceProjection | Rebuildable Trace read model | generation plus trace_id | projector upsert, generation delete, public read through Store |
| SessionProjection | Later rebuildable Session read model | generation plus Jido session_id | projector upsert, generation delete, public read through Store |
| ThreadProjection | Later rebuildable Thread read model | generation plus Jido thread_id | projector upsert, generation delete, public read through Store |
| ThreadEntryProjection | Later ordered entry read model | generation plus thread_id plus entry_seq; unique Jido entry_id | projector create or upsert, generation delete, public read through Store |

Checkpoint bucket identity must never depend on nullable columns. Use projection, generation, bucket_kind, and bucket_value. Store bucket count and algorithm version on ProjectionRun. Startup must reject a profile change while a journal exists.

#### TurnProjection fields

TurnProjection will store:

- Activity and runtime Turn IDs
- Actor ID, Actor definition version, and observed Actor stream version
- stable Action ID and executable kind
- source Signal ID and type
- trace, span, parent span, causation, and cause-Turn IDs
- correlation, request, run, and output IDs
- execution, commit, and settlement states
- state version before and after when Jido exposes them
- directive count and allowlisted summary
- started, committed, settled, and finished times as descriptive data
- terminal output summary, digest, final sequence, redaction, and truncation state
- normalized error class and public summary
- first and last journal positions
- last applied Turn sequence and reducer version

#### TraceProjection fields

TraceProjection will store:

- trace ID and root Activity Turn ID
- causal root span and parent references
- execution state summary
- Turn, success, failure, commit, and settlement counts
- first and last journal positions
- first and last descriptive times
- compact Actor and Action identity sets within configured limits
- reducer version

Turns inside a Trace are ordered by explicit causation and first journal position as a stable tie-breaker. Timestamps are display fields only.

#### Later projection fields

SessionProjection keeps Jido session_id, revision, status, related thread ID, Activity Turn and output references, summary counts, and journal positions.

ThreadProjection keeps Jido thread_id, optional session_id, revision, status, entry count, last Activity Turn and output references, and journal positions.

ThreadEntryProjection keeps Jido entry_id, thread_id, entry_seq, kind, policy-filtered payload, stable refs, occurred_at, and journal position.

### Broadway Producer, Claim, Acknowledgement, and Retry Plan

Use Broadway 1.3.0.

#### Producer and demand

- Implement a custom GenStage producer for each projection topology.
- Start with producer concurrency 1 per topology. Scale database work through bucket ownership and processor or batcher concurrency.
- Subscribe the producer to a best-effort journal wake topic before the first database scan.
- Keep a periodic scan because PubSub wake events are not durable.
- Retain demand that an empty scan cannot satisfy.
- Claim no more eligible buckets or facts than current unsatisfied demand permits.
- Emit one batch for a bucket and mark that bucket in flight until acknowledgement returns.
- Stop timers, wake handling, and new claims in prepare_for_draining/1.

#### Claiming

PostgreSQL will select eligible ProjectionCheckpoint rows with FOR UPDATE SKIP LOCKED. It will update owner, lease expiry, fencing token, and attempt metadata in the same short claim transaction. SKIP LOCKED will not read ActivityFact rows.

SQLite will claim the one bucket through a normal immediate transaction. It will not use SKIP LOCKED or advisory locks.

Lease time comes from database time. PostgreSQL must use statement or clock time, not the transaction-start CURRENT_TIMESTAMP value, for expiry checks. Every claim creates a new fencing token.

#### Batch transaction

The batch handler will:

1. Lock and validate the checkpoint fence.
2. Verify the expected prior cursor and active run state.
3. Sort facts by journal position.
4. Group and reduce each semantic stream in sequence order.
5. Reject the first missing stream sequence or invalid transition.
6. Write the projection rows.
7. Advance the checkpoint to the last successfully applied matching fact.
8. Clear retry state and record success data.
9. Commit one transaction.

The Store returns compact notification descriptors after commit. The batch handler then broadcasts them on a best-effort basis and returns successful messages for Broadway acknowledgement. It never broadcasts from an Ash after_action hook or an Ecto.Multi callback.

#### Acknowledgement and retry

Each Broadway message uses a Jidoka Activity acknowledger. Successful messages release in-flight producer state. Failed messages call a Store failure action with the same fencing token.

Messages use the stable checkpoint bucket as the Broadway partition key and batch key. This keeps one bucket on one processor and batcher. The database cursor and stream sequence still provide the correctness guarantee after a failure.

Retry uses bounded exponential backoff with jitter. The initial defaults are 100 milliseconds, a 30-second cap, and 10 consecutive attempts before blocked. The values are configuration with bounded validation.

A batch failure rolls back the full batch. The producer retries smaller ordered prefixes to identify the first bad fact. It may commit a valid prefix that ends before the bad fact. It must never process a later fact for that bucket until the bad fact is repaired and the bucket is resumed.

Broadway process restart limits are supervision controls. They are not work retry controls.

#### Shutdown and restart

Broadway graceful shutdown will drain current work within its configured allowance. Durable leases and checkpoints remain authoritative after a forced stop or timeout. A new worker reclaims expired leases. Duplicate delivery after a crash is expected.

### PostgreSQL and SQLite Storage Differences

#### Common schema rules

- Use the same table names, field meanings, fact types, state values, and reducer versions.
- Use equivalent unique constraints and check constraints.
- Store maps as PostgreSQL JSONB and SQLite JSON text through the selected Ash layer.
- Index scoped idempotency key.
- Add one unique index on stream kind, stream key, and stream sequence.
- Index journal position.
- Index each projection partition with journal position.
- Index eligible checkpoints by projection, generation, block state, next retry, and lease expiry.
- Index Turn and Trace list order by generation, first journal position, and stable ID.
- Edit both current base migrations and both Ash snapshot sets in place. This follows the current unreleased clean-break policy.

#### Server profile

- Use PostgreSQL and 64 fixed logical buckets per first-phase projection.
- Store the partition algorithm version and bucket count.
- Use a transactional JournalHead row for commit-order-safe allocation.
- Use FOR UPDATE SKIP LOCKED only for checkpoint claims.
- Use short projection transactions with an initial batch size of 100 and batch timeout of 25 milliseconds.
- Start with two concurrent projection transactions per topology. Keep total Activity database concurrency below half of the configured Repo pool.
- Use database clock time for leases.
- Use transaction-level advisory locks only if a future operation cannot use row locks. Never use session advisory locks through the Ecto pool.

#### Desktop profile

- Use SQLite and one logical bucket per projection.
- Keep Repo pool_size 1 and default_transaction_mode immediate.
- Use one producer, one processor, and one batcher per topology.
- Use an initial batch size of 20 and batch timeout of 50 milliseconds.
- Keep every append, projection, and rebuild transaction short.
- Back off after SQLITE_BUSY. Do not spin or start another writer.
- Account for Jido checkpoint writes, Actor command writes, journal appends, and projection writes on the same connection.
- Monitor WAL growth and checkpoint delay during replay.

Profile values must be configurable within bounded ranges. The fixed partition count and algorithm version cannot change while existing facts use them.

### Ordering, Idempotency, and Recovery

#### Append transaction

The Store append flow will:

1. Validate the fact type and schema version.
2. Apply content policy and size bounds.
3. Build the canonical form and digest.
4. Look up the scoped idempotency key as a fast path.
5. Return an exact stored duplicate or reject a conflict.
6. Lock JournalHead.
7. Recheck the idempotency key inside the locked transaction.
8. Lock all affected ActivityStreamHead rows in sorted key order.
9. Verify each required next stream sequence.
10. Advance the durable journal counter for only new facts.
11. Insert the immutable facts.
12. Commit before another allocator can publish a higher position.
13. Send a best-effort producer wake after commit.

If a concurrent insert wins the idempotency key, the losing append must read the stored row in a new statement and compare canonical digests. It must not trust an on-conflict return value as the stored row.

#### Canonical-content rules

Canonicalization has an explicit version. It recursively orders object keys, normalizes JSON numbers under one documented rule, preserves missing versus null, rejects non-finite numbers, preserves Unicode code points, and normalizes timestamps to UTC with microsecond precision before encoding.

The same fixture suite must produce the same digest under PostgreSQL and SQLite. It must cover reordered maps, integer and decimal forms, Unicode, null and missing values, and timestamp precision.

#### Projection ordering

- Journal position orders committed catch-up work.
- Stream sequence orders semantic facts inside one primary stream.
- Causation links order Turns inside a Trace.
- AI source sequence orders frames inside one output run.
- Projection generation isolates rebuild results.
- Query cursors order immutable first journal position plus stable ID inside one generation.
- Timestamps never resolve a conflict.

#### Failure and recovery

- Failure before turn.requested commit stops dispatch.
- Failure after Jido completion does not change the Jido outcome.
- The execution coordinator retries a terminal fact for a bounded period.
- A remaining durability failure is visible through the new Activity-aware result and System health.
- Existing Jidoka.call/4 keeps its current runtime result contract. It emits health and telemetry evidence when Activity durability fails.
- A stale requested Turn is never automatically dispatched after restart.
- Recovery appends indeterminate only after Jido inspection cannot provide stronger evidence.
- A later direct Jido outcome can resolve an indeterminate projection.

### Replay and Rebuild

ProjectionRun states are queued, running, catching_up, validating, active, failed, cancelled, and superseded.

Each run records projection name, generation, mode, profile, partition contract, reducer version, initial cutoff, final cutoff, start and finish times, counts, and normalized error.

#### PostgreSQL rebuild

1. Create an inactive candidate generation and seed checkpoint rows.
2. Record the current JournalHead position as the initial cutoff.
3. Build the candidate through that cutoff with independent leases.
4. Continue catch-up while the active generation keeps serving reads.
5. Lock JournalHead to create a short append barrier.
6. Fence normal candidate claims and record the final cutoff.
7. Let the cutover coordinator drain every candidate bucket through the final cutoff.
8. Verify all candidate bucket checkpoints and fence old-generation workers.
9. Lock ProjectionHead and switch the active run in one transaction.
10. Release the append barrier and resume candidate live projection.
11. Publish one best-effort generation-changed notification.

#### SQLite rebuild

1. Enter Activity projection maintenance state.
2. Stop new live projection claims.
3. Build the inactive generation in small committed batches.
4. Keep journal append transactions short during the build.
5. Pause Activity appends for the final cutover only.
6. Catch the candidate through the final JournalHead position.
7. Switch ProjectionHead in one short transaction.
8. Resume appends and live projection.

An Activity-aware dispatch that reaches the short Desktop cutover returns activity_maintenance. It does not dispatch to Jido.

Do not run a complete SQLite rebuild in one transaction.

#### Read consistency and cleanup

A query resolves the active generation once. All rows and checkpoints in that request use the same generation. Public cursors include generation and cursor version. A cursor from a superseded generation returns cursor_expired.

A failed or cancelled run leaves the old generation active. Old generation cleanup is deferred. The plan requires enough metadata for a later safe cleanup policy.

### Streaming and Reconciliation Plan

Jidoka.Activity.Live will own the transport-neutral live contract.

#### Buffer

- Keep frames in a supervised ETS-backed bounded buffer.
- Use an initial limit of 512 frames or 1 MiB per output, whichever comes first.
- Retain terminal output buffers for five minutes.
- Retain active buffers for at most 30 minutes without progress.
- Insert before broadcast.
- Expose buffer floor, high-water sequence, observer epoch, and gap state.
- Drop hidden reasoning, prompts, provider payloads, tool arguments, and tool results by default.
- Permit only public model output and allowlisted progress metadata.

#### Subscription handshake

subscribe_turn will:

1. Validate scope and cursor.
2. Subscribe the caller to the Turn topic.
3. Resolve the active generation.
4. Read the durable Turn snapshot and projection freshness.
5. Read buffered frames after the caller sequence.
6. Return snapshot, durable journal position, buffer floor, live high-water mark, observer epoch, and frames.

Messages that arrive during steps 3 through 6 stay in the subscriber mailbox. The client deduplicates them against returned frames.

#### Reconnect and gaps

Channel joins and SSE connections use one composite resume value with cursor version, observer epoch, output ID, live sequence, durable generation, and durable position.

If the epoch changed or the requested sequence is below the buffer floor, the service returns a gap marker and the current durable snapshot. The client waits for a terminal durable result when the missing temporary output cannot be recovered.

Phoenix PubSub uses its default PID grouping with Elixir 1.18. The subscription service prevents duplicate subscriptions for one process and topic.

#### Durable terminal reconciliation

The output bridge appends only semantic terminal output facts. The fact contains output ID, run ID, terminal sequence, content digest, public final output or bounded summary, and terminal state.

The post-commit projection notification carries identifiers and positions, not output content. The client reloads the Turn and replaces temporary frames through the terminal sequence.

### Phoenix and Public API Plan

#### Transport-neutral context

Jidoka.Activity and the Jidoka facade will expose:

- start_actor_turn
- get_turn and list_turns
- get_trace and list_traces
- wait_for_turn
- subscribe_turn and unsubscribe_turn
- projection_health
- start_projection_rebuild, get_projection_run, cancel_projection_run
- resume_blocked_projection

These functions return plain values and stable domain errors. They do not expose Ash, Repo, Broadway, Phoenix, Jido process values, or raw telemetry.

List responses use an immutable as_of_journal_position. They order by first_journal_position and stable ID. Default page size is 50. Maximum page size is 200.

wait_for_turn subscribes first and reads the durable snapshot. It waits for a requested commit or settlement state and tolerates projection lag and duplicate notifications.

#### Phoenix adapters

Add these adapters over the public context:

- JSON endpoints for Turn, Trace, list, freshness, and projection-run reads.
- A Phoenix Socket and Activity Channel for live Turn subscriptions.
- An SSE endpoint that uses the same subscription service and resume contract.

Handlers must not call Activity.Store, Ash, Repo, Broadway, or Jido directly.

Channel join returns the subscription snapshot and cursor. Channel messages contain live frames, gap markers, and compact durable-update hints.

SSE uses id fields that carry the composite resume value. It also accepts explicit resume query fields for clients that cannot preserve the full Last-Event-ID.

#### Access policy

Define a transport access policy boundary for principal, action, Actor scope, and content class. Server routes fail closed when no policy is configured. Desktop uses a local policy. This plan does not create a product-wide identity system.

### Telemetry and Health Plan

#### Activity telemetry

Emit low-cardinality metrics for:

- fact append count, latency, batch size, duplicate, conflict, and failure
- adapter coverage, unknown source version, sequence gap, and detach
- producer demand, scan, wake, empty scan, and claim
- projection batch count, size, latency, retry, block, and fencing failure
- journal head and checkpoint lag
- rebuild throughput and generation switch
- PubSub publish success and failure
- live frames, buffer bytes, evictions, gaps, subscribers, and corruption
- query latency, projection_pending, and cursor_expired

Do not use Actor ID, Turn ID, trace ID, request ID, or output ID as metric tags.

#### Health state

Activity health is:

- healthy when required adapters are complete, the journal is available, no partition is blocked, no lease is stale, and lag is within the configured threshold
- degraded when a rebuild or catch-up is active, a best-effort notification failed, a live buffer has gaps, or lag exceeds the warning threshold
- unhealthy when journal access fails, required adapter coverage is missing, a partition is blocked, a generation switch is inconsistent, or lag exceeds the failure threshold

Jidoka.System.health/0 will add a redacted activity section. It will report storage target, profile, journal head, active generations, minimum checkpoint positions, lag counts, retry counts, blocked buckets, oldest lease expiry, current runs, coverage, observer epoch, buffer counts, and checked_at.

Normal health does not replay the full journal. Release audit and an explicit Activity audit may run deterministic replay and digest checks.

### Sequencing and Phase Gates

#### Phase 1: Turn and Trace foundation

- Satisfy the Jido capability gate.
- Add Broadway 1.3.0 and Activity supervision.
- Add the journal, internal heads, runs, checkpoints, Turn, and Trace Resources.
- Add dispatch and observation adapters.
- Add Turn and Trace topologies.
- Add public query, wait, health, replay, and live-stream contracts.
- Add Phoenix transports with fail-closed Server policy.
- Pass both storage targets and the first load gate.

#### Phase 2: Session and Thread views

- Add Session semantic facts and projection.
- Add Thread and Thread Entry semantic facts and projections.
- Reuse the same generation, lease, retry, cursor, policy, and health contracts.
- Pass later projection replay and load gates.

Phase 2 must not start until Turn and Trace have no unresolved correctness defect and meet the first load targets.

### Risks, Open Items, and Non-Goals

#### Risks and mitigations

- **Incomplete Jido evidence:** A telemetry-only design can lose events. Mitigation: production capability gate, coverage state, direct dispatch facts, public inspection, and indeterminate state.
- **Global append serialization:** JournalHead gives safe commit order but limits peak append throughput. Mitigation: semantic facts only, batch append, short transactions, and a load gate before release.
- **SQLite writer contention:** Activity shares one writer with Jido checkpoints and Actor commands. Mitigation: one projection writer, small batches, busy backoff, and rebuild maintenance state.
- **Poison partition:** One invalid fact can stop a bucket. Mitigation: prefix isolation, bounded retry, visible block state, and controlled resume after repair.
- **Notification loss:** PubSub delivery can be lost or duplicated. Mitigation: snapshot and cursor reconciliation; notification is not authority.
- **Sensitive output:** Activity can expose model or tool content. Mitigation: allowlist policy, bounded payloads, redacted health, and default-deny Server transport.
- **Generation split reads:** A request can cross a cutover. Mitigation: resolve one ProjectionHead per request and reject old cursors.
- **Hot partition:** One Actor or Trace can dominate a server bucket. Mitigation: fixed hash distribution, per-bucket lag metrics, capacity tests, and a future versioned repartition plan.

#### Deferred open items

- The product-wide principal and tenant model is not in this plan. Server transports remain disabled without a policy implementation.
- Journal retention and legal deletion rules are not in this plan. Facts are retained indefinitely for this delivery.
- Old generation cleanup timing is not in this plan. Superseded generations remain recoverable.
- A future source may need large output storage. This delivery stores bounded public output and an explicit truncation marker.

No deferred item blocks the Turn and Trace core. The external Jido capability gate is a dependency, not an unresolved design choice.

## Implementation Units

| Unit | Title | Primary files | Depends on |
| --- | --- | --- | --- |
| U1 | Establish dependencies and Activity contracts | mix.exs, mix.lock, lib/jidoka/activity/ | none |
| U2 | Add journal and projection control storage | lib/jidoka/activity/*.ex, priv/repo/ | U1 |
| U3 | Add Activity-aware dispatch and Jido adapters | lib/jidoka/actors.ex, lib/jidoka/runtime.ex, lib/jidoka/activity/observation/ | U1, U2 |
| U4 | Build Broadway projection infrastructure and Turn view | lib/jidoka/activity/projector/, lib/jidoka/activity/turn_projection.ex | U2, U3 |
| U5 | Add Trace projection | lib/jidoka/activity/trace_projection.ex, lib/jidoka/activity/projector/ | U4 |
| U6 | Add temporary output bridge and subscription service | lib/jidoka/activity/live/ | U3 |
| U7 | Add public Activity context and facade APIs | lib/jidoka/activity.ex, lib/jidoka.ex | U4, U5, U6 |
| U8 | Add Phoenix JSON, Channel, and SSE adapters | lib/jidoka_web/, test/jidoka_web/ | U7 |
| U9 | Add generation replay and rebuild | lib/jidoka/activity/replay.ex, lib/jidoka/activity/rebuild.ex | U4, U5 |
| U10 | Integrate supervision, health, release, and operations | lib/jidoka/application.ex, lib/jidoka/system.ex, lib/jidoka/release/, docs/operations/ | U3-U9 |
| U11 | Add Session projection | lib/jidoka/activity/session_projection.ex, lib/jidoka/activity/projector/ | U9, U10 |
| U12 | Add Thread and Thread Entry projections | lib/jidoka/activity/thread_projection.ex, lib/jidoka/activity/thread_entry_projection.ex | U11 |
| U13 | Add benchmarks and capacity gates | bench/activity/, docs/operations/activity.md | U1-U12 |

### U1. Establish dependencies and Activity contracts

- **Goal:** Add Broadway and define stable plain-value contracts before persistence or integration code.
- **Requirements:** R1-R19, R27-R31, R38-R41.
- **Files:** mix.exs, mix.lock, lib/jidoka/activity/execution_reference.ex, lib/jidoka/activity/fact_contract.ex, lib/jidoka/activity/live/frame.ex, lib/jidoka/activity/content_policy.ex, lib/jidoka/activity/canonical.ex, test/jidoka/activity/contracts_test.exs, test/jidoka/activity/canonical_test.exs.
- **Approach:** Add Broadway 1.3.0. Define fact types, versions, execution reference, Turn state values, canonical digest version, live-frame identity, stable errors, and content limits. Add capability checks for the selected Jido dependencies. Keep all values transport-neutral.
- **Test scenarios:** Accept every catalog fact fixture. Reject unknown versions and non-JSON payloads. Prove canonical digests match on both targets. Prove current Jido capability detection reports the correct coverage. Prove content policy removes hidden and tool-sensitive fields.
- **Verification:** Contract fixtures are stable and the production capability gate cannot report a false complete state.

### U2. Add journal and projection control storage

- **Goal:** Add the immutable journal and durable control rows for append, lease, checkpoint, and generation state.
- **Requirements:** R11-R26, R39-R46.
- **Files:** config/config.exs, lib/jidoka/activity/domain.ex, lib/jidoka/activity/journal_head.ex, lib/jidoka/activity/activity_stream_head.ex, lib/jidoka/activity/activity_fact.ex, lib/jidoka/activity/projection_head.ex, lib/jidoka/activity/projection_run.ex, lib/jidoka/activity/projection_checkpoint.ex, lib/jidoka/activity/store.ex, lib/jidoka/activity/store/postgres.ex, lib/jidoka/activity/store/sqlite.ex, priv/repo/postgres/migrations/20261004180608_create_jidoka_actor_persistence.exs, priv/repo/sqlite/migrations/20261006001904_create_jidoka_actor_persistence.exs, priv/repo/postgres/resource_snapshots/, priv/repo/sqlite/resource_snapshots/, test/jidoka/activity/store_contract_test.exs, test/support/storage_case.ex.
- **Approach:** Follow the Actors Store boundary but use batch-oriented Activity operations. Add commit-order-safe JournalHead allocation, ActivityStreamHead continuity, immutable fact creation, scoped idempotency comparison, non-null checkpoint bucket identity, fenced leases, and active-generation pointers. Put target-specific SQL in backend modules.
- **Test scenarios:** Race equal and conflicting idempotency keys. Pause a lower journal allocation and prove a higher allocation cannot commit first. Inject rollback at each append step. Race checkpoint creation. Expire a lease and reject a stale worker. Prove journal holes do not block and stream holes do block. Run every contract on PostgreSQL and SQLite.
- **Verification:** Both targets return the same facts, errors, digests, positions, and checkpoint state for shared fixtures.

### U3. Add Activity-aware dispatch and Jido adapters

- **Goal:** Capture exact Jidoka dispatch context and map public Jido evidence into semantic facts.
- **Requirements:** R1-R10, R13-R19, R27-R29.
- **Files:** lib/jidoka/actors.ex, lib/jidoka/runtime.ex, lib/jidoka/activity/execution_coordinator.ex, lib/jidoka/activity/coverage.ex, lib/jidoka/activity/observation/supervisor.ex, lib/jidoka/activity/observation/jido_turn.ex, lib/jidoka/activity/observation/action_flow.ex, lib/jidoka/activity/observation/ai.ex, test/jidoka/activity/execution_coordinator_test.exs, test/jidoka/activity/observation_test.exs, test/jidoka/runtime_test.exs.
- **Approach:** Create the execution envelope while Stored and Derived Actor data are both available. Assign Signal and Activity IDs explicitly. Append requested before Runtime dispatch. Attach versioned observers before Jido starts. Map allowlisted fields and preserve source sequence. Keep all direct Jido calls in Jidoka.Runtime.
- **Test scenarios:** Capture exact Actor definition revision and stable Action ID. Reject dispatch when requested append fails. Return the same reference for a client retry. Capture admitted, committed, settled, failed, cancelled, timeout, and rejection evidence. Prove a rejection has no runtime Turn ID. Prove missing correlation stays unassociated and produces a coverage gap.
- **Verification:** One real Jido Turn can be located by Activity Turn ID, runtime Turn ID, Signal ID, trace ID, and correlation ID without timestamp inference.

### U4. Build Broadway projection infrastructure and Turn view

- **Goal:** Project Activity facts into a durable Turn read model with safe demand, ordering, retry, and acknowledgement.
- **Requirements:** R20-R28, R39-R46.
- **Files:** lib/jidoka/activity/turn_projection.ex, lib/jidoka/activity/turn_reducer.ex, lib/jidoka/activity/projector/producer.ex, lib/jidoka/activity/projector/acknowledger.ex, lib/jidoka/activity/projector/turn_pipeline.ex, lib/jidoka/activity/projector/notifier.ex, test/jidoka/activity/turn_reducer_test.exs, test/jidoka/activity/turn_pipeline_test.exs, test/jidoka/activity/projector_contract_test.exs.
- **Approach:** Implement one custom database producer and Turn topology. Retain demand, claim fenced buckets, emit one in-flight batch per bucket, commit projection plus checkpoint, send best-effort notifications, and then return for acknowledgement. Add prefix isolation and block state.
- **Test scenarios:** Cover duplicate delivery, commit-before-ack crash, lost acknowledgement, failed publish, producer restart, forced shutdown, lease expiry, stale fence, poison fact, stream gap, retry backoff, and another bucket continuing. Verify the three-part Turn state model and evidence precedence.
- **Verification:** A Turn projection always matches deterministic replay through its checkpoint.

### U5. Add Trace projection

- **Goal:** Build trace summaries from correlated facts without timestamp ordering.
- **Requirements:** R20-R26, R29, R39-R46.
- **Files:** lib/jidoka/activity/trace_projection.ex, lib/jidoka/activity/trace_reducer.ex, lib/jidoka/activity/projector/trace_pipeline.ex, test/jidoka/activity/trace_reducer_test.exs, test/jidoka/activity/trace_pipeline_test.exs.
- **Approach:** Reuse the producer, acknowledger, lease, retry, and notification infrastructure with independent Trace checkpoints and generations. Order causal relationships explicitly and use first journal position only as a stable tie-breaker.
- **Test scenarios:** Project multi-Turn traces, nested causation, missing parents, duplicate facts, failed child Turns, and out-of-order arrival with source sequence. Prove timestamps cannot change causal order.
- **Verification:** Trace counts, root, state summary, and Turn membership match a full fact replay.

### U6. Add temporary output bridge and subscription service

- **Goal:** Deliver low-latency public model output with explicit gap and durable-reconciliation behavior.
- **Requirements:** R30-R37, R47.
- **Files:** lib/jidoka/activity/live/supervisor.ex, lib/jidoka/activity/live/buffer.ex, lib/jidoka/activity/live/output_bridge.ex, lib/jidoka/activity/live/subscription.ex, lib/jidoka/activity/live/resume_cursor.ex, test/jidoka/activity/live/buffer_test.exs, test/jidoka/activity/live/subscription_test.exs, test/jidoka/activity/live/output_bridge_test.exs.
- **Approach:** Receive public Jido AI stream events in a supervised bridge. Apply content policy. Insert frames before PubSub broadcast. Use bounded ETS storage and one shared subscribe-first handshake. Append only terminal semantic output facts.
- **Test scenarios:** Cover exact duplicates, conflicting duplicate sequence, out-of-order frames, subscription during broadcast, buffer eviction, epoch change, reconnect, terminal success, failure, cancellation, and indeterminate Turn. Prove hidden content never enters a frame or fact.
- **Verification:** A client receives all retained frames or one explicit gap and a durable snapshot.

### U7. Add public Activity context and facade APIs

- **Goal:** Expose stable execution, query, wait, replay-control, and health contracts without storage or runtime leakage.
- **Requirements:** R38-R49.
- **Files:** lib/jidoka/activity.ex, lib/jidoka/activity/cursor.ex, lib/jidoka/activity/view.ex, lib/jidoka.ex, test/jidoka/activity_test.exs, test/jidoka_test.exs.
- **Approach:** Add Activity-aware start, get, list, wait, subscribe, health, rebuild, and resume functions. Resolve one active generation per query. Add bounded keyset cursors and projection_pending detection.
- **Test scenarios:** Query before projection, after commit, after settlement, during lag, during rebuild, and after generation switch. Test default and maximum page sizes, stable snapshot pages, cursor expiry, wait timeout, and compact agent-facing responses.
- **Verification:** Human, Phoenix, and agent callers receive the same IDs, states, revision data, freshness, and redaction.

### U8. Add Phoenix JSON, Channel, and SSE adapters

- **Goal:** Expose the Activity context through consistent Phoenix transports without making Phoenix authoritative.
- **Requirements:** R30-R41, R47-R49.
- **Files:** lib/jidoka_web/endpoint.ex, lib/jidoka_web/router.ex, lib/jidoka_web/channels/activity_socket.ex, lib/jidoka_web/channels/activity_channel.ex, lib/jidoka_web/controllers/activity_controller.ex, lib/jidoka_web/controllers/activity_sse_controller.ex, lib/jidoka_web/activity_access.ex, test/support/channel_case.ex, test/jidoka_web/channels/activity_channel_test.exs, test/jidoka_web/controllers/activity_controller_test.exs, test/jidoka_web/controllers/activity_sse_controller_test.exs.
- **Approach:** Use one transport-neutral subscription handshake. Add JSON snapshot and list endpoints, a Channel topic per Turn, and an SSE stream. Apply access policy before any query or subscription. Keep Server default deny.
- **Test scenarios:** Cover unauthorized Server access, Desktop local access, Channel join snapshot, duplicate broadcasts, SSE Last-Event-ID resume, epoch mismatch, gap marker, disconnect cleanup, slow consumer, and terminal reconciliation.
- **Verification:** Channel and SSE produce equivalent snapshot, frame, gap, and durable-update semantics.

### U9. Add generation replay and rebuild

- **Goal:** Rebuild any projection from facts without corrupting active reads.
- **Requirements:** R20-R26, R39-R46.
- **Files:** lib/jidoka/activity/replay.ex, lib/jidoka/activity/rebuild.ex, lib/jidoka/activity/projection_run.ex, lib/jidoka/activity/store.ex, test/jidoka/activity/replay_test.exs, test/jidoka/activity/rebuild_test.exs.
- **Approach:** Build inactive generations in bounded batches. Use initial and final cutoffs, fenced workers, deterministic validation, one active pointer switch, and generation-aware cursors. Apply the Server and Desktop cutover procedures from this plan.
- **Test scenarios:** Crash before initial cutoff, during replay, during catch-up, before switch, after switch, and before notification. Append facts at every boundary. Resume a stale worker after switch. Cancel and fail a run. Prove the old generation remains active.
- **Verification:** Active reads never combine generations and the candidate digest matches deterministic replay.

### U10. Integrate supervision, health, release, and operations

- **Goal:** Make Activity observable, restart-safe, release-safe, and documented on both targets.
- **Requirements:** R8-R10, R42-R49.
- **Files:** lib/jidoka/application.ex, lib/jidoka/system.ex, lib/jidoka_web/telemetry.ex, lib/jidoka/release/schema.ex, lib/jidoka/release/audit.ex, lib/jidoka/release/backup.ex, docs/operations/storage.md, docs/operations/activity.md, CONCEPTS.md, test/jidoka/application_test.exs, test/jidoka/release/schema_check_test.exs, test/jidoka/release/audit_test.exs, test/jidoka/release/backup_test.exs, test/jidoka/storage/schema_contract_test.exs, test/jidoka/system_test.exs.
- **Approach:** Start Repo and PubSub, then critical Activity ingest, then Jido. Start projection supervision after Jido so a projector failure does not restart execution. Extend schema and backup validation. Add low-cost Activity health and explicit audit. Document ownership, recovery, policy, replay, and target profiles.
- **Test scenarios:** Assert child order and rest_for_one behavior. Stop the ingest adapter and prove Jido restarts. Stop a projector and prove Jido stays up. Validate all tables, indexes, defaults, constraints, snapshots, backup, restore, audit, and redacted health on both targets.
- **Verification:** A release cannot start in strict mode with missing observation coverage or an invalid Activity schema.

### U11. Add Session projection

- **Goal:** Project Jido Session snapshots after Turn and Trace gates pass.
- **Requirements:** R50-R51.
- **Files:** lib/jidoka/activity/session_projection.ex, lib/jidoka/activity/session_reducer.ex, lib/jidoka/activity/projector/session_pipeline.ex, test/jidoka/activity/session_reducer_test.exs, test/jidoka/activity/session_pipeline_test.exs.
- **Approach:** Add versioned Session facts and a separate topology. Preserve Jido Session identity and revision. Store only Activity references and policy-safe summaries.
- **Test scenarios:** Cover revision advance, duplicate snapshot, skipped revision, status changes, Turn association, replay, rebuild, and both storage targets.
- **Verification:** SessionProjection is a deterministic view and cannot change Jido Session state.

### U12. Add Thread and Thread Entry projections

- **Goal:** Project ordered Jido Thread and Entry values without creating a second conversation authority.
- **Requirements:** R50, R52-R53.
- **Files:** lib/jidoka/activity/thread_projection.ex, lib/jidoka/activity/thread_entry_projection.ex, lib/jidoka/activity/thread_reducer.ex, lib/jidoka/activity/projector/thread_pipeline.ex, test/jidoka/activity/thread_reducer_test.exs, test/jidoka/activity/thread_pipeline_test.exs.
- **Approach:** Preserve Jido thread_id, revision, entry_id, and entry_seq. Use the common content policy, partition, lease, generation, cursor, and replay contracts.
- **Test scenarios:** Cover ordered entries, duplicate entry ID, sequence gap, revision gap, Activity refs, content redaction, replay, rebuild, and both targets.
- **Verification:** Thread and Entry views match Jido-owned fixtures and never accept direct client writes.

### U13. Add benchmarks and capacity gates

- **Goal:** Prove that safe ordering and dual-storage profiles meet initial production targets.
- **Requirements:** R15-R26, R30-R37, R42-R46.
- **Files:** bench/activity/append_bench.exs, bench/activity/projection_bench.exs, bench/activity/live_fanout_bench.exs, bench/activity/rebuild_bench.exs, docs/operations/activity.md.
- **Approach:** Add repeatable Server and Desktop datasets and report append latency, projection throughput, checkpoint lag, retry amplification, pool use, SQLite busy time, WAL growth, PubSub fan-out, buffer memory, and rebuild impact. Keep benchmark work outside ExUnit.
- **Test scenarios:** Run steady state, burst, hot partition, poison fact, node loss, expired lease, forced shutdown, rebuild under writes, long SQLite reader, external SQLite writer, and notification loss.
- **Verification:** The measured release gates in the Verification Contract pass and no correctness assertion fails under load.

## Verification Contract

### Focused correctness tests

- Run Activity contract, canonicalization, Store, reducer, projector, live, replay, API, supervision, release, schema, and System tests with MIX_TARGET=server.
- Run the same applicable tests with MIX_TARGET=desktop.
- Use SQL Sandbox allowances for Broadway worker processes on PostgreSQL.
- Keep Desktop database tests synchronous.
- Use process monitors and explicit state barriers. Do not use timing sleeps as proof of ordering.

The test matrix must include:

- duplicate and conflicting append races
- lower-position transaction held open while another append waits
- journal holes and stream gaps
- projection and checkpoint rollback at each injected step
- commit before acknowledgement
- publish before and after worker loss
- expired lease and stale fencing token
- poison fact with another healthy bucket
- producer demand retained across an empty scan
- lost wake followed by periodic scan
- graceful drain and forced shutdown
- observer restart and old-epoch open Turns
- rejected, failed, cancelled, timed out, indeterminate, committed, and settled Turns
- subscribe-before-snapshot race
- duplicate, corrupt, and out-of-order live frames
- reconnect with and without retained buffer
- generation rebuild and cutover crashes
- PostgreSQL competing claimers
- SQLite one-writer contention
- Session and Thread replay after Phase 2

### Repository gates

Run these commands from jidoka:

- mix deps.get
- MIX_TARGET=server mix compile --warnings-as-errors
- MIX_TARGET=server mix precommit
- MIX_TARGET=desktop mix compile --warnings-as-errors
- MIX_TARGET=desktop mix test
- mix format --check-formatted
- git diff --check

Confirm fresh PostgreSQL and SQLite migrations, Ash snapshots, release schema checks, backup, restore, and audit include every Activity table and invariant.

No Jido repository command or edit is part of this plan. Jidoka integration tests must identify the exact selected Jido versions and prove the required public capability contract.

### Load and benchmark gates

Use semantic facts only. Do not include raw token volume.

#### Server release gate

- Load at least 1,000,000 facts with 64 buckets.
- Sustain 500 appended semantic facts per second for 15 minutes.
- Keep append p95 below 100 milliseconds and p99 below 250 milliseconds.
- Keep projection lag p99 below 2 seconds in steady state.
- Keep Activity use below half of the configured Repo pool.
- Recover a killed projector with no lost projection and no duplicate public row.
- Continue healthy buckets while one bucket is blocked.
- Fan out one live output to 500 subscribers without losing a retained frame.

#### Desktop release gate

- Load at least 100,000 facts with one bucket.
- Sustain 25 appended semantic facts per second for 15 minutes.
- Keep append p95 below 150 milliseconds.
- Keep projection lag p99 below 5 seconds in steady state.
- Produce no unhandled SQLITE_BUSY error.
- Keep each write transaction below 100 milliseconds at p99.
- Keep Jido checkpoint write p95 within 20 percent of its baseline during projection catch-up.
- Complete a bounded rebuild without an inconsistent active generation.

#### Common correctness gate

- Every projection digest must match deterministic replay at the measured journal head.
- Every client test must either receive retained frames or an explicit gap.
- Retry amplification must remain below 1.1 in steady state without injected failures.
- No metric or health payload may contain protected content.

If a target misses a latency or throughput gate, implementation must tune batch and concurrency values without weakening ordering, fencing, checkpoint, or content-policy rules.

## Definition of Done

- R1-R53 and AE1-AE14 are implemented or, for R50-R53, completed in the stated later phase.
- U1-U13 meet their test scenarios and verification statements.
- The selected Jido dependency satisfies the production observation and correlation gate.
- Activity remains separate from Actor events and Jido execution ownership.
- The journal gives commit-order-safe catch-up positions and stable idempotency behavior.
- Turn and Trace projections recover from every tested crash window.
- Broadway holds no authoritative cursor, retry, lease, or replay state.
- Temporary output reconciles with durable output and reports every unrecoverable gap.
- Server transports fail closed without policy.
- PostgreSQL and SQLite schemas, snapshots, release checks, backup, restore, audit, and shared fixtures agree.
- Health and telemetry are useful and contain no protected content.
- Server and Desktop load gates pass.
- Documentation defines authority, fact and sequence namespaces, content policy, recovery, replay, storage profiles, and operational controls.
- No Jido file is changed as part of this implementation.
- Dead-end helpers, temporary compatibility code, debug output, and abandoned experiments are removed from the final diff.

## Appendix

### Repository Sources

- AGENTS.md
- CONCEPTS.md
- lib/jidoka/actors.ex
- lib/jidoka/actors/actor_event.ex
- lib/jidoka/actors/replay.ex
- lib/jidoka/actors/store.ex
- lib/jidoka/actors/store/postgres.ex
- lib/jidoka/actors/store/sqlite.ex
- lib/jidoka/runtime.ex
- lib/jidoka/application.ex
- lib/jidoka/system.ex
- lib/jidoka/release/schema.ex
- lib/jidoka/release/audit.ex
- docs/operations/storage.md
- docs/solutions/architecture-patterns/separate-durable-actor-definitions-from-runtime-lifecycle.md
- test/jidoka/actors/store_contract_test.exs
- test/support/storage_case.ex

### Primary External Sources

- Broadway 1.3.0 package and release metadata: https://hex.pm/packages/broadway and https://hex.pm/api/packages/broadway/releases/1.3.0
- Broadway custom producer guide: https://broadway.hexdocs.pm/custom-producers.html
- Broadway ordering, batching, acknowledgement, failure, testing, and shutdown: https://broadway.hexdocs.pm/Broadway.html and https://broadway.hexdocs.pm/architecture.html
- Broadway producer drain callback: https://broadway.hexdocs.pm/1.3.0/Broadway.Producer.html
- GenStage demand and buffering: https://gen-stage.hexdocs.pm/1.3.2/GenStage.html
- Ash transactions and notifier timing: https://ash.hexdocs.pm/Ash.html#transact/3 and https://ash.hexdocs.pm/notifiers.html#transactions
- PostgreSQL sequence limits: https://www.postgresql.org/docs/current/functions-sequence.html
- PostgreSQL transaction isolation: https://www.postgresql.org/docs/current/transaction-iso.html
- PostgreSQL row and advisory locks: https://www.postgresql.org/docs/current/sql-select.html and https://www.postgresql.org/docs/current/explicit-locking.html
- PostgreSQL JSON behavior: https://www.postgresql.org/docs/current/datatype-json.html
- SQLite isolation, transactions, WAL, and AUTOINCREMENT: https://www.sqlite.org/isolation.html, https://www.sqlite.org/lang_transaction.html, https://www.sqlite.org/wal.html, and https://www.sqlite.org/autoinc.html
- AshSqlite transaction guidance: https://hexdocs.pm/ash_sqlite/transactions.html
- Phoenix Channel reliability: https://phoenix.hexdocs.pm/channels.html#fault-tolerance-and-reliability-guarantees
- Phoenix PubSub 2.3.0: https://phoenix-pubsub.hexdocs.pm/Phoenix.PubSub.html
