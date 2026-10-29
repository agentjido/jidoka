---
title: Global Conversational Onboarding - Plan
type: feat
date: 2026-10-28
artifact_contract: ce-unified-plan/v1
artifact_readiness: implementation-ready
product_contract_source: ce-plan-bootstrap
execution: code
---

# Global Conversational Onboarding - Plan

## Goal Capsule

- **Objective:** Add one durable onboarding workflow that connects a usable chat model, registers the single owner, creates the permanent Jido Actor, and gates all product features until completion.
- **Product authority:** The confirmed first-run flow in this plan governs user-visible behavior.
- **Technical authority:** `Jidoka.Onboarding` is the only public coordinator for onboarding state and transitions.
- **Security authority:** AshAuthentication owns passwords and sessions. `Jidoka.Credentials` owns encrypted provider keys. The onboarding record never stores secrets.
- **Execution profile:** Implement data and transition contracts first. Add connection verification, global gates, Jido provisioning, and the guided LiveView in that order.
- **Stop conditions:** Stop if a compatible ReqLLM model cannot be selected without inventing a quality score, or if a route can bypass the global gate.
- **Tail ownership:** Run focused tests for each unit, both storage-target schema checks, `mix precommit`, and desktop and mobile browser checks.

---

## Product Contract

### Summary

Jidoka starts with one short action: start and name the main agent. The default name is Jido. Jido then runs a deterministic system scan inside a conversation-shaped interface. The flow registers the single owner, connects and verifies a compatible model, creates the permanent Jido Actor, and opens the normal workbench.

The onboarding workflow is global. A refresh or process restart resumes from durable progress. No Actor, Action, System, Settings, session, or MCP feature is available before onboarding completes.

### Problem Frame

The current onboarding page is an authenticated provider form. Its completion check accepts detected harnesses and local servers even though normal chat uses ReqLLM. The seeded Actor also uses a fixed OpenAI model. A clean development database creates a completed owner and three Actors, so the normal startup path hides first-run behavior.

The new flow needs one coordinator because onboarding will grow. It must keep security and data ownership clear. It must not make the LiveView, the user record, or the Actor record a second workflow engine.

### Actors

- A1. **Prospective owner:** Starts local Jidoka, names Jido, sees sanitized scan results, and creates the owner account.
- A2. **Authenticated owner:** Enters a provider key when needed, approves the recommended model, retries failures, and finishes setup.
- A3. **Deterministic Jido guide:** Presents fixed messages and controls before a model is verified. It never receives or submits a password or provider key.
- A4. **Model-backed Jido:** The permanent Actor that becomes available after onboarding completes.

### Requirements

**Durable workflow**

- R1. Jidoka shall store one global onboarding record with a fixed identity and durable milestones.
- R2. `Jidoka.Onboarding` shall own initialization, scan result normalization, connection selection, owner reconciliation, model verification, Jido provisioning, completion, and route decisions.
- R3. The coordinator shall reject stale or invalid transitions and shall make repeated valid transitions idempotent.
- R4. A refresh or process restart shall resume at the next unmet onboarding condition without a duplicate owner, Actor, or session.

**Guided first run**

- R5. The first view shall contain one primary action to start the agent and one optional name field with `Jido` as the default.
- R6. After start, the UI shall use the normal agent-and-conversation visual language and shall show real scan progress, sanitized findings, and one question or action at a time.
- R7. The deterministic guide shall keep the free-text chat composer disabled until a verified model and the permanent Jido Actor are ready.
- R8. The completed flow shall open the normal workbench with Jido selected and model-backed chat available.

**Model connection**

- R9. The scan shall report configured ReqLLM providers, detected local model servers, and detected harnesses without persisting raw system output.
- R10. Only a ReqLLM-compatible model that supports the required chat contract may satisfy onboarding.
- R11. The recommendation policy shall try the configured Jido AI `capable` alias first, then use explicit provider preference and required capability filters.
- R12. The UI shall label the result as a recommendation. It shall not claim an absolute intelligence rank.
- R13. Detected harnesses and unresolved local models may appear as findings, but they shall not satisfy onboarding until an adapter can provide the same ReqLLM chat contract.
- R14. A candidate model shall pass a bounded live probe after owner registration before completion.

**Owner and secrets**

- R15. Owner registration shall use the current single-owner email and password strategy.
- R16. An unauthenticated user may start and scan only in the Desktop loopback profile. Hosted scanning shall require an authenticated owner in this iteration.
- R17. Provider credentials shall not be saved before the owner is registered and authenticated.
- R18. Provider keys shall remain in the AshCloak credential resource. Passwords shall remain in the AshAuthentication user resource.
- R19. The onboarding record, rendered page, logs, telemetry, and deterministic transcript shall not contain passwords, provider keys, environment values, raw session identifiers, or raw scan output.
- R20. Registration shall close after the owner account exists and shall not disclose owner details to another visitor.

**Global gate and completion**

- R21. The onboarding record shall be the global completion authority. `User.onboarding_completed_at` may remain as an audit field, but route decisions shall not use it alone.
- R22. The gate shall cover the root route, all protected LiveViews, controller entry points, settings mutations, session creation, MCP token use, and MCP tools.
- R23. The gate shall allow only first-run, registration, sign-in, sign-out, authentication callbacks, required static assets, and development-only diagnostics before completion.
- R24. Completion shall require an owner, a verified compatible model, and one durable permanent Jido Actor.
- R25. A later model outage shall not erase completed security onboarding. Normal chat shall report the connection failure and direct the owner to repair it.

**Actor ownership and development**

- R26. Onboarding shall create or revise Jido through the Jidoka Actor boundary. It shall not write Jido runtime checkpoint data.
- R27. The selected model shall be stored in Jido's durable Actor definition, not only in onboarding state.
- R28. The normal fresh development startup shall not auto-create a completed owner or import Alice, Bob, and Charlie.
- R29. Jido shall be the default lead Actor after completion and the selected name shall be its durable display name.

### Key Flows

- F1. **Configured model is available**
  - **Trigger:** A1 starts Jido on a fresh Desktop database.
  - **Actors:** A1, A3
  - **Steps:** Jido scans, stores a normalized recommendation, asks for owner registration, reconciles the new owner, probes the model, provisions Jido, and completes setup.
  - **Outcome:** The workbench opens with A4 selected.
  - **Covered by:** R1-R16, R21-R29

- F2. **A provider key is required**
  - **Trigger:** The scan finds no configured compatible model.
  - **Actors:** A1, A2, A3
  - **Steps:** The user registers first, returns to onboarding, selects a provider, enters the key, receives a model recommendation, and runs the probe.
  - **Outcome:** The encrypted key remains in the credential store and setup completes only after verification.
  - **Covered by:** R14-R24

- F3. **Onboarding is interrupted**
  - **Trigger:** The browser refreshes or Jidoka restarts before completion.
  - **Actors:** A1 or A2, A3
  - **Steps:** The coordinator reads the singleton, derives owner presence, repairs a stale registration milestone, and resumes at the next unmet condition.
  - **Outcome:** Progress continues without duplicate durable objects.
  - **Covered by:** R1-R4, R21, R24

- F4. **A step fails**
  - **Trigger:** Scan, credential save, model probe, or Actor provisioning fails.
  - **Actors:** A2, A3
  - **Steps:** Jido reports the failed step, keeps earlier valid milestones, and offers a bounded retry or another compatible choice.
  - **Outcome:** The workflow remains incomplete and recoverable.
  - **Covered by:** R3, R4, R14, R17-R19, R24

### Acceptance Examples

- AE1. **Fresh start:** Given no owner and no onboarding record, when the root route opens, then only the Start your Agent view is available and product routes redirect to onboarding. Covers R1, R5, R21-R23.
- AE2. **Public secret rejection:** Given no owner, when a client tries to save a provider key, then the coordinator rejects the transition and neither the onboarding record nor the credential table changes. Covers R17-R19.
- AE3. **Harness-only scan:** Given a ready coding harness and no ReqLLM-compatible model, when scanning ends, then the harness appears as a finding and onboarding still requires a model connection. Covers R9, R10, R13.
- AE4. **Registration recovery:** Given registration succeeds but the callback cannot update onboarding, when the owner next opens onboarding, then owner reconciliation advances the workflow safely. Covers R3, R4, R15, R21.
- AE5. **Idempotent completion:** Given Jido already exists and setup is complete, when completion is retried, then the same Actor remains and no second owner or session is created. Covers R3, R4, R24, R26-R29.
- AE6. **Full gate:** Given incomplete onboarding, when the owner requests Actors, Actions, System, Settings, or MCP, then Jidoka redirects browser traffic or returns a stable setup-required API response. Covers R21-R23.
- AE7. **Secret redaction:** Given a provider key was submitted, when state, HTML, logs, and errors are inspected, then the key is absent and only the normalized provider and model identifiers remain. Covers R18-R19.
- AE8. **Successful handoff:** Given a verified model and owner, when Jido provisioning succeeds, then onboarding completes and the workbench opens with Jido selected and the composer enabled. Covers R7, R8, R24, R27, R29.

### Success Criteria

- A clean Desktop database reaches working Jido chat without a manual seed command.
- Every incomplete state has one visible next action and one safe retry path.
- No protected browser or MCP entry point bypasses the global gate.
- The database contains one onboarding record, one owner, and one permanent Jido Actor after repeated completion attempts.
- The onboarding table contains no secret value.

### Scope Boundaries

**Deferred for later**

- Add a Jido Harness adapter that can satisfy the ReqLLM chat contract.
- Add broad compatibility policy for unknown local models.
- Add email verification, passwordless sign-in, OIDC, passkeys, or magic links.
- Add a hosted bootstrap secret or operator provisioning flow beyond the current single-owner registration contract.
- Give the model-backed Jido agent tools to inspect or retry onboarding.

**Outside this workflow's ownership**

- Provider account creation and provider billing.
- Actor runtime checkpoint storage and recovery.
- General post-onboarding provider repair UX beyond existing Settings and chat error handling.

---

## Planning Contract

### Key Technical Decisions

- KTD1. **Use a fixed-key singleton resource behind one coordinator.** Add a normal Ash resource with the primary key `global`. Give it a non-null phase, agent name, normalized connection identifiers, verification time, and completion time. Keep its resource actions private to `Jidoka.Onboarding`. This supports both AshPostgres and AshSqlite and gives later onboarding work one extension point. Governs R1-R4, R21.
- KTD2. **Make transitions atomic and phase-checked.** Each transition accepts one expected phase and uses Ash's atomic transaction defaults. Concurrent initialization uses upsert on the singleton primary key. A stale browser reloads the current snapshot instead of forcing a transition. Governs R2-R4.
- KTD3. **Keep scan execution transient and persist only its decision.** Do not store command output, executable paths, versions, local endpoint responses, model lists, or environment values. Persist only the scan time and the normalized selected source, provider, and model. A scan interrupted by restart runs again. Governs R9, R19.
- KTD4. **Use a deterministic compatibility policy, not a guessed intelligence score.** Resolve the configured `capable` alias when its provider is configured. Otherwise, use `ReqLLM.available_models/1` with required chat, tool, and streaming capabilities plus an explicit provider preference. A bounded live probe proves current execution. Governs R10-R14.
- KTD5. **Separate human-only security actions from the guide.** Jido explains registration and key entry, but AshAuthentication owns the password form and `Jidoka.Credentials` owns key encryption. The guide receives only success or failure state. (session-settled: user-approved — chosen over a free-text NLP interview: the system cannot guarantee a model before setup and must not handle secrets through chat.) Governs R15-R20.
- KTD6. **Use the singleton as the gate authority.** `Jidoka.Onboarding.complete?/0` and its route decision API drive the Plug, LiveView hook, root redirect, authentication redirects, and MCP decision. Update the legacy user completion timestamp in the final coordinator transition only. (session-settled: user-directed — chosen over per-user onboarding state: Jidoka is a single-owner system and the whole product must stay closed until setup completes.) Governs R21-R25.
- KTD7. **Preserve the current first-owner contract and reduce its exposure.** Desktop permits public start and scan only on the loopback-bound profile. Hosted requires authentication before scan. Registration closes after the owner exists. Record the missing hosted bootstrap proof as deferred security work instead of implying that the first claimant is verified. Governs R15, R16, R20, R23.
- KTD8. **Provision Jido through the Actor API.** Build the Jido document from one template, inject the chosen name and exact model, and call the idempotent create-or-revise Actor boundary. Do not save runtime state in onboarding. (session-settled: user-directed — chosen over a temporary tutorial agent: Jido remains the permanent anchor after setup.) Governs R24, R26, R27, R29.
- KTD9. **Reconstruct deterministic conversation from milestones.** The onboarding record owns milestones, not messages. The LiveView renders the fixed guide transcript from the current snapshot. Normal Jido sessions begin after handoff. This avoids a second message store and prevents raw scan data from entering chat history. Governs R4, R6-R8, R19.
- KTD10. **Use progressive disclosure in the normal visual language.** Keep the first view minimal. After Start, reuse or extract the agent rail and conversation shell. Reveal registration, connection, and retry controls inside the conversation. (session-settled: user-directed — chosen over a separate advanced setup page: the user asked for a fully conversational path into the main design.) Governs R5-R8.
- KTD11. **Treat completion as stable.** Do not move the global state backward when a provider later fails. The normal runtime reports the model error and the owner repairs it in Settings. Governs R25.

### High-Level Technical Design

```mermaid
flowchart TB
  Root[Root request] --> Gate{Global onboarding complete?}
  Gate -->|yes| Workbench[Jido workbench]
  Gate -->|no| Welcome[Start and name Jido]
  Welcome --> Scan[Deterministic system scan]
  Scan --> Candidate{Compatible model found?}
  Candidate -->|yes| Owner[Register or sign in owner]
  Candidate -->|no| Owner
  Owner --> Reconcile[Reconcile owner milestone]
  Reconcile --> Model{Candidate available?}
  Model -->|no| Credential[Save encrypted provider key]
  Credential --> Recommend[Recommend compatible model]
  Recommend --> Probe[Bounded live model probe]
  Model -->|yes| Probe
  Probe -->|failed| Credential
  Probe -->|passed| Provision[Create or revise permanent Jido Actor]
  Provision -->|failed| Provision
  Provision -->|ready| Complete[Atomic completion]
  Complete --> Workbench
```

The singleton phase uses `welcome`, `owner_required`, `connection_required`, `provisioning`, and `complete`. Scanning does not get a durable phase because a process can stop during an external check. The coordinator keeps the previous durable phase until it has a normalized result.

### System-Wide Impact

- **Storage:** Add one resource, two target-specific migrations, two snapshot sets, and release schema assertions.
- **Authentication:** Registration and sign-in redirects use global state. A successful registration is reconciled on the next coordinator read because the callback is not part of the create-user transaction.
- **Authorization:** Browser, LiveView, service mutation, and MCP paths use the same coordinator decision.
- **Credentials:** The existing AshCloak table remains the only persisted provider-secret store.
- **Actors:** Remove the Alice, Bob, and Charlie default path. Jido becomes the single lead Actor and receives the selected model in its durable definition.
- **Startup:** Fresh development no longer creates a completed owner or imports example Actors by default.
- **Operations:** Desktop production continues to use encrypted SQLite. Server uses its existing database security and secret configuration.

### Risks and Dependencies

- The LLM catalog has capability metadata but no stable intelligence score. The plan uses the product's `capable` alias and calls the result a recommendation.
- A live model probe can cost money and can fail for network or rate-limit reasons. Keep the prompt and output bound small, show retry, and never complete on probe failure.
- A global gate in only one web layer is incomplete. Tests must cover direct HTTP, connected LiveView navigation, mutation handlers, and MCP bearer access.
- Registration can succeed while coordinator reconciliation fails. Reads must repair this state idempotently.
- A new table affects both supported data layers and the release schema contract.
- The current hosted first-owner contract does not prove claimant identity. This plan closes registration after claim but defers a stronger hosted bootstrap method.

### Sources and Research

- `lib/jidoka_web/live/onboarding_live.ex` owns the current scan, key save, and per-user completion flow.
- `lib/jidoka_web/live_user_auth.ex` shows the current LiveView-only gate.
- `lib/jidoka/ai_connections.ex` and `lib/jidoka/ai_connections/detector.ex` show that harness readiness is not a ReqLLM chat contract.
- `priv/actors/charlie.json` fixes the current model to `openai:gpt-4o-mini`.
- `docs/solutions/architecture-patterns/separate-durable-actor-definitions-from-runtime-lifecycle.md` requires Jidoka to own durable Actor definitions and Jido to own runtime state.
- [Phoenix LiveView security model](https://phoenix-live-view.hexdocs.pm/1.2.13/security-model.html) requires authorization at mount and at protected events.
- [Ash API](https://ash.hexdocs.pm/Ash.html) documents upsert and atomic action behavior used by the singleton.
- [AshCloak design](https://ash-cloak.hexdocs.pm/how-does-ash-cloak-work.html) supports the existing encrypted credential boundary.
- [OWASP Authorization Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html) requires deny-by-default checks on every request path.
- [OWASP Session Management Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Session_Management_Cheat_Sheet.html) requires session renewal after authentication.
- [OWASP Secrets Management Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Secrets_Management_Cheat_Sheet.html) supports secret separation and redaction tests.

---

## Implementation Units

### U1. Add the durable onboarding coordinator

- **Goal:** Create the global state resource and make `Jidoka.Onboarding` the only workflow API.
- **Requirements:** R1-R4, R19, R21
- **Files:** `lib/jidoka/onboarding.ex`, `lib/jidoka/onboarding/domain.ex`, `lib/jidoka/onboarding/state.ex`, `config/config.exs`, `priv/repo/sqlite/migrations/`, `priv/repo/postgres/migrations/`, `priv/repo/sqlite/resource_snapshots/`, `priv/repo/postgres/resource_snapshots/`, `lib/jidoka/release/schema.ex`, `lib/jidoka/release/migrator.ex`, `test/jidoka/onboarding_test.exs`, storage schema fixtures and tests
- **Approach:** Add a fixed-key resource with private create and phase-specific update actions. Add a sanitized snapshot struct or map at the coordinator boundary. Initialize with upsert. Reconcile owner presence on every read. Keep raw scan results and secrets outside the record.
- **Execution note:** Start with failing tests for concurrent initialization, valid transitions, stale transition rejection, restart resume, and secret absence.
- **Patterns to follow:** `lib/jidoka/credentials/provider_credential.ex`, `lib/jidoka/sessions/session.ex`, and the dual-storage schema contract.
- **Test scenarios:** New state, concurrent initialization, every valid transition, invalid transition, stale phase, owner reconciliation, completed-state stability, and serialized state inspection.
- **Verification:** Focused coordinator tests pass on Desktop. Server compile and schema-contract tests pass with the Postgres resource definition.
- **Dependencies:** None.

### U2. Select and verify a compatible model

- **Goal:** Replace detection-only completion with a deterministic compatible model recommendation and bounded live probe.
- **Requirements:** R9-R14, R17-R19
- **Files:** `lib/jidoka/onboarding.ex`, `lib/jidoka/ai_connections.ex`, `lib/jidoka/ai_connections/detector.ex`, `test/jidoka/onboarding_test.exs`, `test/jidoka/ai_connections_test.exs`, `test/support/ai_connection_detector_stub.ex`
- **Approach:** Normalize scan findings for display. Use `ReqLLM.available_models/1` and the configured model aliases to produce candidates from configured providers. Treat harnesses as findings only. Accept a local model only when ReqLLM resolves its required capabilities. Add an injectable probe boundary for deterministic tests.
- **Execution note:** Characterize the current false-positive harness behavior before changing completion policy.
- **Patterns to follow:** `Jidoka.Credentials.statuses/0`, ReqLLM availability, and the existing detector injection in tests.
- **Test scenarios:** Capable alias available, provider fallback, harness-only scan, unknown local model, no provider, probe success, probe timeout, rate limit, and secret-free errors.
- **Verification:** AI connection and coordinator tests prove that only a probed compatible model advances to provisioning.
- **Dependencies:** U1.

### U3. Apply the global security gate

- **Goal:** Make the coordinator's completion decision govern every browser and MCP product entry point.
- **Requirements:** R15-R23, R25
- **Files:** `lib/jidoka_web/router.ex`, `lib/jidoka_web/live_user_auth.ex`, `lib/jidoka_web/controllers/page_controller.ex`, `lib/jidoka_web/controllers/auth_controller.ex`, `lib/jidoka_web/plugs/`, `lib/jidoka/authentication/mcp.ex`, `lib/jidoka_web/plugs/mcp_bearer_auth.ex`, authentication and MCP tests
- **Approach:** Add one shared gate decision with explicit allow behavior. Keep `/onboarding` available before authentication. Restrict scan by authentication profile. Close registration after the owner exists. Reconcile after authentication callbacks and on each onboarding snapshot. Return a stable setup-required MCP response without account details.
- **Execution note:** Add direct-request and connected-LiveView bypass tests before changing route behavior.
- **Patterns to follow:** Existing `LiveUserAuth` hooks, AshAuthentication controller callbacks, and MCP bearer error normalization.
- **Test scenarios:** Fresh root redirect, public Desktop onboarding, Hosted scan denial, registration before and after owner claim, incomplete-owner redirects, direct protected route, LiveView navigation, protected event, MCP token before and after completion, and sign-out.
- **Verification:** Authentication, route, LiveView, and MCP tests prove the same gate result on each path.
- **Dependencies:** U1.

### U4. Provision the permanent Jido Actor

- **Goal:** Replace the seeded Charlie path with one idempotent permanent Jido Actor that uses the selected model and name.
- **Requirements:** R24-R29
- **Files:** `priv/actors/`, `lib/jidoka/onboarding.ex`, `lib/jidoka/seeds.ex`, `lib/jidoka/startup.ex`, `lib/jidoka/accounts/development_seed.ex`, `config/dev.exs`, `lib/jidoka_web/live/actor_workbench_live.ex`, Actor, seed, startup, and workbench tests
- **Approach:** Add one Jido template. Inject agent name and exact model before calling the Actor create-or-revise boundary. Make the operation idempotent. Stop normal development startup from creating a completed owner or importing example Actors. Select Jido as the lead Actor.
- **Execution note:** Preserve the Actor-definition/runtime boundary and prove that retries do not write checkpoint state or duplicate Actor history.
- **Patterns to follow:** `Jidoka.Seeds.actor_document/2`, `Jidoka.create_actor/1`, `Jidoka.revise_actor/3`, and the durable Actor lifecycle learning.
- **Test scenarios:** First provision, retry with same data, retry after partial failure, selected name, selected model, no duplicate Actor, no duplicate session, and no runtime checkpoint write.
- **Verification:** Seed, Actor lifecycle, runtime lifecycle, session, and workbench tests pass with Jido as the lead Actor.
- **Dependencies:** U1, U2.

### U5. Build the guided conversational LiveView

- **Goal:** Replace the setup form with the minimal start view and a progressive conversation-shaped workflow.
- **Requirements:** R5-R8, R15-R20, R24
- **Files:** `lib/jidoka_web/live/onboarding_live.ex`, `lib/jidoka_web/live/onboarding_live.html.heex`, `lib/jidoka_web/live/actor_workbench_live/components.ex`, `lib/jidoka_web/components/layouts.ex`, `assets/css/jidoka_ui.css`, `assets/css/actor_workbench.css`, onboarding and browser tests
- **Approach:** Render the welcome state first. After Start, use the agent rail and conversation shell. Render deterministic messages from coordinator milestones. Show actual async scan state. Link to the existing registration form and return to onboarding after registration. Show provider-key controls only to the authenticated owner. Redirect to Jido after atomic completion.
- **Execution note:** Build accessible controls for each state before visual polish. Do not add a free-text composer before handoff.
- **Patterns to follow:** `ActorWorkbenchLive` shell, shared agent mark components, current async scan handling, and the approved visual sketch.
- **Test scenarios:** Welcome, custom name, scan progress, sanitized findings, registration call to action, authenticated key entry, failure retry, refresh resume, completion redirect, keyboard focus, desktop width, and mobile width.
- **Verification:** LiveView tests pass. Browser inspection shows no overflow or hidden actions at desktop and mobile widths.
- **Dependencies:** U1-U4.

### U6. Remove bypasses and run release validation

- **Goal:** Prove the full flow and both storage targets meet the global contract.
- **Requirements:** R1-R29
- **Files:** Cross-cutting tests, release schema fixtures, operations documentation, and any missed direct service entry point
- **Approach:** Run a bypass search for direct completion, credential mutation, session creation, and MCP access. Add one end-to-end first-run test with a fake model. Update operational documentation for fresh development startup and hosted first-owner risk.
- **Execution note:** Treat a bypass or secret exposure as a release blocker.
- **Patterns to follow:** Existing release audit, schema contract, authentication operations guide, and `mix precommit` alias.
- **Test scenarios:** Complete fresh flow, process restart, concurrent browser sessions, probe failure and retry, registration callback repair, one global row, one owner, one Jido Actor, secret scan, and completed-state model outage.
- **Verification:** All focused suites, `MIX_TARGET=server mix compile --warnings-as-errors`, storage schema contracts, `mix precommit`, and browser checks pass.
- **Dependencies:** U1-U5.

---

## Verification Contract

| Gate | Command or check | Applies to | Done signal |
|---|---|---|---|
| Coordinator | `mix test test/jidoka/onboarding_test.exs` | U1, U2, U4 | State, ranking, probe, reconciliation, and idempotency cases pass |
| Connection discovery | `mix test test/jidoka/ai_connections_test.exs test/jidoka/credentials_test.exs` | U2 | Detection stays sanitized and credentials stay encrypted |
| Web gate | `mix test test/jidoka_web/authentication_test.exs test/jidoka_web/live/onboarding_live_test.exs` | U3, U5 | Public and protected routes follow the global state |
| MCP gate | `mix test test/jidoka/authentication/mcp_test.exs` | U3 | Incomplete setup cannot use an MCP bearer token |
| Actor handoff | `mix test test/jidoka/seeds_test.exs test/jidoka/runtime_lifecycle_test.exs test/jidoka/sessions_test.exs test/jidoka_web/live/actor_workbench_live_test.exs` | U4 | One Jido Actor uses the selected model and opens normally |
| Storage contract | `mix test test/jidoka/storage/schema_contract_test.exs` | U1, U6 | Desktop schema contains the singleton and required constraints |
| Server build | `MIX_TARGET=server mix compile --warnings-as-errors` | U1, U6 | Postgres resource and release schema compile without warnings |
| Full quality gate | `mix precommit` | U1-U6 | Compile, dependency, format, and full tests pass |
| Browser desktop | Inspect first run and completed handoff at a desktop width | U5, U6 | No overflow, fake waiting, inaccessible control, or early composer |
| Browser mobile | Inspect the same states below 720 px | U5, U6 | Rail, conversation, registration action, and retry controls remain usable |
| Secret audit | Search state rows, rendered HTML, captured logs, and errors with a unique test key | U1-U6 | The unique key appears only in the encrypted credential boundary |

---

## Definition of Done

- The singleton onboarding state exists on Desktop and Server storage targets.
- `Jidoka.Onboarding` is the only workflow coordinator and returns a sanitized snapshot.
- Invalid, stale, and concurrent transitions fail safely.
- A coding harness alone cannot complete onboarding.
- A compatible model is recommended and passes a bounded live probe after registration.
- No provider key can be persisted through onboarding before owner registration.
- The global gate protects every product LiveView, controller path, session mutation, and MCP entry point.
- Registration closes after the single owner exists.
- Fresh development startup reaches first run without a seeded completed owner.
- One permanent Jido Actor uses the selected name and model.
- The first view is minimal. Later steps use the agent-and-conversation visual language.
- Refresh and process restart resume safely.
- Repeated completion creates no duplicate owner, Actor, session, or onboarding row.
- Onboarding state, HTML, logs, telemetry, and errors contain no submitted secret.
- Both storage-target contracts, focused tests, full tests, and browser checks pass.
- Dead-end code and obsolete Alice, Bob, and Charlie first-run paths are removed from the final diff.
