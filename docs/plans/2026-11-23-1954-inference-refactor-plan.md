---
title: Simplify Jidoka Inference
type: implementation-plan
date: 2026-11-23
last_reviewed: 2026-11-23
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Simplify Jidoka Inference

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective** Give Jidoka callers a smaller Inference API. Then shorten the code paths behind it and keep database usage tracking inside Inference.
- **Means** Move the Jido callbacks to one client. Migrate the product callers to named operations before removing forwarding modules and unused queries.
- **Authority** This request authorizes the plan file. A later implementation request can authorize local code changes and standard local checks.
- **Stop conditions** Pause removal if a supported caller outside this repository still needs an old function. Pause if the refactor requires a change to the usage schema or credential policy.
- **Next executor** The Jidoka maintainer or an implementation agent with local-write authority.

## Product Contract

### Summary

Refactor the public API first. Refactor the implementation second. Keep durable inference usage in Jidoka's selected database.

### Problem Frame

The current root has 44 delegate declarations. It serves product callers, startup, and Jido execution. The usual model request passes through the root, Executor, and a second forwarding module before it reaches ReqLLM. Settings and onboarding also assemble connection and provider data from several operations. [Inference root](../../lib/jidoka/inference.ex) · `Executor` · `ReqLLM transport`

### Actors

- The owner sets up a model in onboarding or manages connections in Settings.
- The Agent author selects a model from the capability catalog.
- Jido calls the configured inference client.
- A Jidoka developer reads recent usage records through the context.

### Requirements

| ID | Requirement |
| --- | --- |
| R1 | Give product callers explicit operations for models, connections, provider keys, and usage. Put the Jido execution callbacks on one dedicated client. |
| R2 | Reduce the number of modules and forwarding steps behind the public operations. Keep policy and storage code at their current ownership boundaries. |
| R3 | Preserve model availability and selection, onboarding authorization and retry, Settings connection status, and credential precedence. |
| R4 | Keep durable usage inside Inference. Preserve recorded data, request and stream results, and the existing behavior when a usage write fails. |

### Key Flows

- The owner scans, chooses a model, confirms the choice, and verifies it. Onboarding saves the verified model as `models.fast`.
- Settings shows provider status and local model server state. Only the existing authorized flows can change keys.
- Jido selects the configured client. The client sends a request to ReqLLM and records usage when the result or stream terminal event arrives.

### Acceptance Examples

- A model that fails its probe leaves onboarding at verification and leaves the saved model alone. The owner can retry or select a different model.
- Settings shows known local servers before any network check. Refresh updates their ready state and model lists. Provider key actions accept supported string IDs and reject unknown IDs.
- Jido selects the new client and receives the same response or error shape for text, streams, structured output, and embeddings.
- A completed stream stores one usage record. Repeated terminal observations retain that row. A request that returns no usage leaves the counters empty. A write failure preserves the inference result.

### Success Criteria

The root exposes 11 product operations and one startup entry point. One client owns model execution. The removed wrappers have zero production references, and existing configuration and usage rows can still be read.

### Scope Boundaries

The plan covers the Inference boundary and the caller changes needed for the refactor. It preserves the current product behavior, credential encryption, database layout, and Jido dependency. Usage reporting UI, billing reconciliation, retention policy, and Agent execution are outside this plan.

### Key Decisions

- Keep usage in the Inference context.
- Keep current result shapes and persisted meanings. Treat API cleanup as a migration of application callers.

### Rejected Alternatives

A new generic `execute/2` operation would hide the different argument and result contracts that Jido checks. Keep named operations on the client.

### Dependencies

The current Jido behavior and ReqLLM 1.30.0 supply the execution contract. Settings, Ash storage, and the existing credential vault supply durable storage. [Jido client contract](../../deps/jido/lib/jido/ai/inference_client.ex) · [Dependencies](../../mix.exs)

### Outstanding Questions

No decision blocks the first unit. A supported caller outside this repository would require a compatibility decision before removal. The Jidoka maintainer owns that decision.

### Sources

- The current request and previous request for database usage tracking.
- [Boundary rules](../architecture/module-boundaries.md) · [Onboarding contract](../architecture/onboarding.md) · [Earlier capability review plan](2026-11-14-1625-capability-retention-review-plan.md)

## Planning Contract

### Product Contract Preservation

Product Contract unchanged. This plan uses the direct request and the current application behavior. The preceding local change supplied the usage baseline before this plan was requested.

### Current System

| Surface | Current behavior |
| --- | --- |
| Product API | Settings and onboarding call Inference for keys and scans. Agent authoring calls `available_models/0`. Startup calls `sync_credentials/0`. Catalog enumeration and several boolean helpers have test callers only. [Settings](../../lib/jidoka_web/live/settings_live.ex) · [Onboarding](../../lib/jidoka/onboarding.ex) · [Jidoka API](../../lib/jidoka.ex) · [Startup](../../lib/jidoka/startup.ex) |
| Execution | The root implements all 22 Jido callbacks. Executor applies observation and embedding result conversion. The ReqLLM transport forwards calls and resolves some Ollama operations. Jido validates all callback arities and supports a per-action client override. [Jido selection](../../deps/jido/lib/jido/ai/inference_client/selection.ex) · `Executor` · `ReqLLM transport` |
| Model and connection policy | Selection and Configuration both canonicalize model references during a write. Discovery forwards to the scanner. Settings merges server descriptions with scan results. Onboarding scans, assesses, probes, and saves. `Selection` · [Configuration](../../lib/jidoka/inference/configuration.ex) · `Discovery` · [Onboarding](../../lib/jidoka/onboarding.ex) |
| Local usage changes | Added `list_usage/1`, an Ash resource and table on each storage target, a recorder, and a supervised ReqLLM stream handler. Embeddings request usage internally and keep their two existing result forms. The duplicate transport behavior was removed. The default SQLite `mix precommit` run passed 267 tests. The PostgreSQL migration was generated and the development build compiled. Database execution of the PostgreSQL migration remains unverified. [Usage](../../lib/jidoka/inference/usage.ex) · [Stream handler](../../lib/jidoka/inference/usage/stream_tracker.ex) · [SQLite migration](../../priv/repo/sqlite/migrations/20261124014753_create_inference_usage.exs) · [PostgreSQL migration](../../priv/repo/postgres/migrations/20261124014752_create_inference_usage.exs) |

### Target System

The product API has 11 operations.

```elixir
# Models
available_models()
configured_model(role, opts \\ [])
configure_model(role, model, opts \\ [])
verify(model, opts \\ [])

# Connections
scan_connections(opts \\ [])
local_model_servers(opts \\ [])

# Provider credentials
provider_statuses()
put_provider_credential(provider_id, api_key)
delete_provider_credential(provider_id)
import_environment_credentials()

# Usage
list_usage(limit \\ 50)
```

Jido selects `Jidoka.Inference.Client` from application configuration. Client implements the 22 required callback arities and uses one usage recording path. `Inference.sync_credentials/0` remains a startup entry point.

#### Functions to consolidate

| Current functions or steps | Final contract |
| --- | --- |
| `scan` and `assess` | `scan_connections/1` returns one `Assessment` with findings, model choices, and a recommendation. Discovery can show an installed local model before it passes verification. Onboarding owns the Guide transition. |
| Settings scan and merge of server descriptions with detection results | `local_model_servers/1` returns complete rows. The default reads known server descriptions and their initial state. `refresh?: true` uses the local detector in the existing async task and returns the same row shape. Full assessment also checks harnesses. |
| `providers`, `fetch_provider`, `configured_providers`, and `provider_statuses` | `provider_statuses/0` supplies one display list. Onboarding selects a provider from the full list it already loaded and filters that list for display. Key commands accept string IDs and independently validate them against the current supported provider catalog. |
| `models`, `connected_models`, and `available_models` | `available_models/0` supplies the model IDs Agent authoring can use. Reuse the same candidate query inside assessment and compatibility checks. Remove the catalog enumeration and status flags after the caller check. |
| `configured_models` and `configured_model` | `configured_model/2` reads one role. Assessment needs only the `:fast` role. Resolve just that role while preserving assessment fallback when a saved value is malformed or cannot be read. |
| `compatible?` and `usable?` | Keep compatibility in Catalog. A caller gets the recommendation from the assessment result. Neither predicate needs its own public function. |

Keep `verify/2` and `configure_model/3` explicit. Onboarding requires a live probe even when the chosen model is already the default. On a retry after successful verification, it can align the saved value without a second probe. Keep save, delete, and environment import as distinct credential commands. They change different sets of records and have different result contracts. [Onboarding verification](../../lib/jidoka/onboarding.ex#L293) · [Provider picker](../../lib/jidoka_web/live/onboarding_live.ex#L338) · [Credential commands](../../lib/jidoka/inference/credentials.ex#L65)

### Key Technical Decisions

- **KTD1. Move the contract before the forwarding code.** Add the client and the new connection operations while the old calls still work. Switch Jido configuration and migrate application callers before removing legacy entries. This keeps each intermediate state callable and gives the refactor one integration path. Governs R1 and R3 in U1 and U2.
- **KTD2. Give each product operation one policy owner.** Fold Selection into Configuration. Canonicalize once per write and keep normal checks and the trusted post-probe onboarding path. Fold Discovery into the scan operations and use one detector for local servers. Replace the assessment's full role map with one `:fast` lookup and preserve its current fallback. Give Credentials one trusted provider resolver for mutations and one ReqLLM sync path for startup, save, and delete. Keep startup's bulk load and mutation sync's read of the current record. Remove catalog work that only supplies retired views. Governs R2 and R3 in U2 and U3.
- **KTD3. Put each ReqLLM callback in one client.** Merge Executor and its production transport into the configured client. Use explicit callback functions and shared request and stream recording helpers. Use ReqLLM stubs or fixtures for internal tests and the existing Jido context override for Agent tests. Remove the private transport override after a caller search. A second complete client contract would repeat the existing design. Governs R1, R2, and R4 in U1 and U3.
- **KTD4. Keep the usage storage contract.** Keep both migrations, existing rows, bounded newest-first reads, and payload-free records. Use one inference request identity and an idempotent terminal record. Keep ReqLLM's terminal stream event for lazy streams. Keep write failures isolated from inference results and reuse the existing outcome telemetry. Governs R4 in U3 and U4.

### System Boundaries and Change Surface

| Surface | Planned change | Contract to preserve |
| --- | --- | --- |
| Product and Phoenix entry points | Use the context API and the public Jidoka operations required by the boundary rules. Add root operations only for Web calls that need them. | Settings and onboarding routes, visible states, ownership checks, and credential errors. Keep the transport client out of Web. [Boundary rules](../architecture/module-boundaries.md) |
| Jido configuration and probing | Set `:jido, :ai_inference_client` to the new client. Move Probe to that client inside the context. | All callbacks, per-action override, option forwarding, Ollama resolution, bounded probe, and error mapping. |
| Model Settings and credentials | Reduce duplicate parsing, status lookups, and sync branches where they have the same inputs. | Scoped Settings precedence, catalog preference order, environment override, encrypted store, import partial-success result, and no atom creation from inputs. |
| Usage and release | Keep the table and release schema checks. Move recording entry points with the client. | Preserve first result on duplicate terminal observations. Leave missing counts empty. Preserve stream laziness, cancel behavior, and supervisor handler cleanup. |

### Implementation Units

#### U1. Add the Jido client and move framework dispatch

- **Dependencies** None.
- **Outcome and requirements** Jido selects the new client. Existing app callers work during migration. Covers R1 and R3.
- **Affected surfaces and direction** Add `Jidoka.Inference.Client` above the current Executor. Change the default Jido client in [config](../../config/config.exs). Keep the existing context override. Inventory callback arities and local callers, including tests and configuration.
- **Tests and verification** Use Jido's actual selection function to validate every callback arity. Test its context override. Route a deterministic text and stream response through the client and run a compile check.
- **Completion signal** Framework dispatch can change without moving a product caller or changing usage writes.

#### U2. Migrate product callers to the small API

- **Dependencies** None.
- **Outcome and requirements** Onboarding, Settings, Agent authoring, and startup use the target operations. Covers R1 and R3.
- **Affected surfaces and direction** Add connection operations to the root. Reuse the local detector for Settings refresh and reserve harness checks for the full assessment. Update the injected scanner and the offline stubs for these two paths. Use one full provider status list for picker selection and display filters. Move mutation validation for string provider IDs to Credentials. Use existing Web authorization. Keep the verified-model save order and the alignment step on an onboarding retry. Keep the migration bridges until the caller scan passes.
- **Tests and verification** Use the onboarding and Settings LiveView suites, the onboarding context tests, and the Agent definition tests. Cover failed probe, verified retry without a second probe, provider search and selection, known and unknown provider IDs, and environment override. Verify that local refresh preserves all server rows and runs only local detection.
- **Completion signal** All product callers use the named operations. References to old functions are limited to temporary bridges, tests for private rules, or a supported caller recorded for a compatibility decision.

#### U3. Remove forwarding modules and simplify the request path

- **Dependencies** U1 and U2.
- **Outcome and requirements** The client directly owns ReqLLM calls. The context owns product policy and one usage path. Covers R2, R3, and R4.
- **Affected surfaces and direction** Fold the product forwarding modules into their policy owners. Remove the full catalog view, aggregate role read, raw scan, and helper predicates after all callers move. Consolidate provider resolution and sync in Credentials. Then fold `Executor` and `transport` into Client and update Probe. Keep one usage path with a bounded write and an idempotent record. For streaming, reuse the existing stream terminal event and ID. Keep the observer registered under normal supervision. Retire the four-argument convenience stream when the caller check is clear.
- **Tests and verification** Run the Inference and credential suites. Check recommendation fallback, model eligibility, environment precedence at startup and after key changes, and import partial results. Prove the two embedding result forms, stream laziness, stop and error paths, duplicate terminal events, no usage on lookup-only operations, and returned result when storage fails. Check that model and status metadata contain no request bodies.
- **Completion signal** Production paths need no Executor, production transport, Selection, or Discovery forwarding module. Supported function arities on the client pass Jido validation.

#### U4. Check the integrated refactor and update the architecture

- **Dependencies** U3.
- **Outcome and requirements** The documented API, actual exports, caller paths, and durable read and write behavior agree. Covers R1 through R4.
- **Affected surfaces and direction** Update affected API notes in the README or architecture documents. Recheck the inference boundary exports and application supervision. Keep only required public value types and OTP children exported. Inspect both migration files and the release schema. The refactor requires no new migration.
- **Tests and verification** Run the repository gates and the SQLite lifecycle and release schema tests. Confirm that a pre-refactor usage row can be read through `list_usage/1`. Record the PostgreSQL check separately if the user authorizes a Server-target test.
- **Completion signal** All required gates pass and the removed functions have no supported caller.

### Work Graph

Initial frontier U1 and U2. The client switch and the product caller migration can proceed independently. Both paths feed U3, then U4 checks the final integration. The U1 client is the prerequisite for removing root execution functions. U2 supplies the evidence for removing the old product operations.

### Verification Contract

| Gate | Requirements | Evidence and pass condition |
| --- | --- | --- |
| Jido dispatch | R1 | The configured client passes Jido's real callback validation, and the per-action override still selects a stub. |
| Product flows | R1, R3 | Onboarding, Settings, Agent authoring, and credential tests pass through normal entry points. |
| Execution and usage | R2, R4 | Usage tests prove one row per observed operation, stream terminal handling, result shapes, and write failure handling. The call-site scan and source review confirm the removed forwarding modules. |
| Storage and integration | R1–R4 | SQLite schema, rollback, and backup tests pass. The default program compiles with warnings as errors. `mix precommit` passes. |

Run from the repository root with the normal development toolchain. Use local test data and stub provider requests.

```sh
mix test test/jidoka/inference test/jidoka/ai_connections_test.exs test/jidoka/credentials_test.exs
mix test test/jidoka/onboarding_test.exs test/jidoka/agent_definitions_test.exs test/jidoka_web/live/onboarding_live_test.exs test/jidoka_web/live/settings_live_test.exs
mix test test/jidoka/release/schema_check_test.exs test/jidoka/storage/sqlite_lifecycle_test.exs test/jidoka/release/backup_test.exs
mix format --check-formatted
mix compile --force --warnings-as-errors
mix precommit
git diff --check
```

### Rollout and Recovery

Move the configured Jido client and product callers before contracting the API. If the new client fails selection or dispatch during that interval, restore the former configuration and retain the migration bridges. Code rollback can keep the usage table and rows because this plan preserves the schema. Use the standard migration command for the already-present usage migrations in any fresh test database.

### Risks and Assumptions

- The current search covers this application, its docs and tests, and the pinned Jido contract. Check supported downstream callers before removing a public function. Use a targeted migration bridge if one exists.
- The recorder adds a database write to observed calls. Keep the existing write timeout and test a failing write. Keep lazy streams lazy and avoid adding a second write for the same stream.
- Some operations return no usage. Cache replay can return a stream without a ReqLLM terminal request event. Treat recorded cost as an estimate for the observed request paths.

### Open Planning Decisions

No blocking decision for U1. The Jidoka maintainer decides the compatibility window if the U2 caller check finds a supported external caller. Server-target test execution requires the authority specified by the repository instructions.

### Definition of Done

The context API matches the listed operations, Jido calls one dedicated execution client, and the old production forwarding layers are removed. The product, execution, and usage checks pass. Existing model settings, provider credentials, and usage records remain readable. Documentation names the final boundaries and the repository's standard gates pass.

### Planning Sources

- [Client and usage tests](../../test/jidoka/inference/client_test.exs) · [Connection tests](../../test/jidoka/ai_connections_test.exs) · [Settings LiveView tests](../../test/jidoka_web/live/settings_live_test.exs)
- [Release schema](../../lib/jidoka/release/schema.ex) · [Storage lifecycle tests](../../test/jidoka/storage/sqlite_lifecycle_test.exs) · [Development commands](../../README.md)

## Implementation verification

- The context has 11 product operations and one startup entry point. Jido
  selects the client and checks all 22 callbacks. A caller check found no
  references to the removed operations in application code, configuration,
  scripts, or tests. [Context](../../lib/jidoka/inference.ex) · [Client](../../lib/jidoka/inference/client.ex)
- The tests cover Settings refresh, onboarding verification and retry,
  partial credential import, both embedding result forms, stream completion
  and errors, usage write failure, and reading an existing usage row.
- `mix precommit` passed 271 tests on SQLite, including the schema, lifecycle,
  and backup checks. `mix compile --force --warnings-as-errors` passed with
  the normal development configuration. The PostgreSQL usage migration and
  release schema received a source review.

## Adapter Results

- Markdown is canonical at `docs/plans/2026-11-23-1954-inference-refactor-plan.md`.
- HTML and Beadwork were outside the requested output.
