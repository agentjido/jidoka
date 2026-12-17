---
title: Refactor Jidoka into a Chat-first Agent organization
type: implementation-plan
date: 2026-11-14
last_reviewed: 2026-11-20
artifact_contract: kata-plan/v1
artifact_readiness: planning-blocked
domain: software
execution: code
product_contract_source: direct-request
---

# Refactor Jidoka into a Chat-first Agent Organization

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Make Jidoka a simple Chat product that runs a durable hierarchy of Jido Agents behind each user-facing Workspace.
- **Means:** Keep one permanent main Agent, derive primary UI visibility from Workspace ownership, delegate durable Work Contracts through one default Jido Signal Bus, and use Jido packages for runtime, Chat, files, tools, web work, and optional coordination.
- **Authority:** This plan authorizes no code change, commit, push, package release, data reset, or deployment. It defines work in Jidoka and names package prerequisites that need separate authority in their owning repositories.
- **Stop conditions:** Stop a unit before it changes root reset retention, child archive behavior, Chat-to-Workspace cardinality, multi-Agent Chat participation, or VSM role identity until the owner resolves OQ1, OQ2, OQ3, OQ4, or OQ5. U1-U6 and U17 depend on none of OQ1-OQ5 and form the executable frontier (see Work Graph); U7 also needs P1 and P2. Stop if a required Jido package contract differs from the grounded contract in this plan. Preserve unrelated worktree changes.
- **Next executor:** A principal Elixir and OTP engineer who can change Jidoka and coordinate separate package work.

## Product Contract

### Summary

Jidoka is a Chat-first product for a general user who wants a highly capable AI system. The product presents a small set of concepts. It hides the Agent hierarchy, delegation machinery, runtime processes, and optional coordination system until the user asks for detail.

The first user is Mike Hostetler. The design must stay simple for a general user. It must still expose enough depth for an expert to inspect work, authority, evidence, and failure.

### Problem Frame

The current product has strong Agent, Chat, Session, operation, schedule, storage, and recovery parts. Its primary UI still centers on an Agent workbench. The workbench also contains a prototype Workspace surface. The current Agent model has no parent hierarchy. Workspace ownership does not define user-visible Agents. Delegated work has no durable parent-to-worker contract. Jidoka also has two catalogs and several recovery coordinators.

The product vision needs one coherent model:

```text
human operator
  -> permanent main Agent
     -> Workspace-owning Agents shown in the main UI
        -> hidden worker Agents shown only in Debug details
```

Chat is the normal user surface. A Workspace is the durable boundary for Chat context, artifacts, delegated authority, active Work, and its Agent subtree.

### Actors

- **Human operator:** The one authenticated owner. The operator grants ultimate authority to the main Agent and approves work that current policy marks as sensitive.
- **Main Agent:** The permanent first Agent with stable ID `jido`. It is created during onboarding. It cannot be archived or permanently deleted.
- **Workspace-owning Agent:** An Agent with a dedicated Workspace. It appears in the primary UI and gives the operator a Chat boundary for a role or area of work.
- **Worker Agent:** An Agent without a dedicated Workspace. It has one parent, receives a bounded Work Contract, and appears only in Debug details.
- **External service:** A model provider, MCP server, or third-party service reached through Jido Connect and current Jidoka policy.

### Requirements

- **R1. Chat-first product:** Chat must be the primary UI for every conversation. A direct conversation with one Agent is still a Jido Chat conversation.
- **R2. Permanent main Agent:** Onboarding must create or resume the stable `jido` Agent. It cannot be archived or permanently deleted. A separate reset command can restore it after OQ1 is resolved.
- **R3. Rooted Agent hierarchy:** Every non-root Agent must have exactly one parent. A parent can create children only within its effective authority. Authority can stay equal or narrow down the tree. It can never expand down the tree. The authenticated human owner sets the main Agent's maximum grant. The main Agent cannot expand that grant.
- **R4. Workspace-derived visibility:** Jidoka must not store a second `visible` flag. An active dedicated Workspace makes an Agent visible in the primary UI. An Agent without one is a hidden Worker. Only the main Agent can grant or archive a Workspace. Each non-root Workspace owner must be a direct child of the main Agent.
- **R5. Durable isolated Workspaces:** Every Workspace-owning Agent must have one isolated, durable Jido Workspace. Desktop uses durable local files. Server uses the selected durable object-backed file storage. In-memory storage is test-only.
- **R6. Scoped Worker file access:** A Worker must receive only scoped access to the nearest Workspace-owning ancestor. Cross-Workspace work must not grant silent access to another Workspace.
- **R7. Durable Work Contract:** Every work item, delegated or direct, must have one durable Work Contract with a goal, scope, authority grant, required result, done check, evidence rules, limits, and reporting destination. A direct request, such as an operator's Chat message, gets a default contract that the system fills in. The contract follows the Jidoka Work System (JWS) Work Contract v1 (see Planning Sources).
- **R8. Separate execution attempts:** A Work Contract is not an Agent Operation. A Work Contract can use zero or more Agent Operations as execution attempts. Attempts run one at a time, or as a set of candidate attempts that run together, after which the delegator selects one. Each Agent Operation remains one durable request to one Agent and one Jido Turn, and belongs to exactly one Work Contract.
- **R9. Simple default Bus:** Jidoka must supervise one default Jido Signal Bus at startup. Every Agent can resolve it through trusted runtime context, but publish and subscribe actions still follow its grants. The Bus carries Work Contract references, status, result notices, grants, and artifact references. It must not carry file bytes. The durable Work Contract store is the restart authority.
- **R10. Agent creation:** The main Agent and an authorized child can instantiate a child from a reusable Agent definition or from a new LLM-generated definition. A live child always has one parent. A reusable definition is not a shared live Agent.
- **R11. Promotion:** The main Agent can promote an existing Worker. Promotion keeps the Agent ID and history, reparents it directly under the main Agent, gives it a Workspace, and makes it visible.
- **R12. Archive instead of delete:** The supported user action for a non-root Agent is archive. Archive must preserve Chat, Work, evidence, and artifact history. The subtree effect and restore policy remain blocked by OQ2. Permanent Agent deletion must leave normal product surfaces.
- **R13. Progressive disclosure:** Level 1 shows Chat and Workspace. Level 2 shows Work details, progress, approvals, evidence, sources, cost, and delegated work. Level 3 shows the full hierarchy, Workers, Work Contracts, Agent Operations, Bus delivery, runtime state, recovery state, and optional VSM Cells.
- **R14. Jido Work System:** The main Agent and Workspace-owning Agents must use the complete trusted Jido skill package. Workers receive Work Contracts and only the specialist skills that their work needs.
- **R15. Package-first ownership:** Jidoka must use Jido Core, Jido Chat, Jido Connect, Jido Workspace, Jido Browser, and Jido VSM for their owned behavior. It must not create a second Agent runtime, Chat model, tool catalog, connection path, file runtime, web browser, or VSM runtime.
- **R16. Optional transparent VSM:** A Workspace can use a Jido VSM Cell for complex coordination. The operator must not have to select or understand VSM. Cell state must be inspectable in Debug details. OQ5 must decide whether package-internal Cell roles are separate durable Jidoka Agents or derived runtime roles below one durable Cell Agent.
- **R17. Simple public words:** Normal UI copy must use the smallest useful vocabulary: Agent, Chat, Workspace, Work, and Approval. Corporate metaphors, Bus, Work Contract, Agent Operation, and VSM are internal or Debug terms.
- **R18. Sensible onboarding default:** First run must produce the main Agent, its durable Workspace, one default Bus, and the first Chat. It must not create a list of empty role Agents.
- **R19. Cross-Workspace work:** A request from one Workspace to another must use the default Bus and route through the main Agent. The source Agent proposes the durable Work Contract. The main Agent becomes the delegator and assigns it to the target Workspace owner. The assigned grant must be no wider than the requester's effective grant. Agents must not share a mutable Workspace to coordinate.
- **R20. Durable restart and scale:** Desktop and Server must restore the hierarchy, Workspaces, open Work Contracts, Chat handoffs, and optional VSM intent after restart. A bounded test must prove at least 100 durable Agents without duplicate identity, lost parent links, or an unbounded primary UI list.
- **R21. Deferred ecosystem parts:** Jido HTN is out of scope. Tune is a future package dependency after its current reorganization. Jido Memory is required in the product vision, but its Jido v3 package does not exist yet. Jidoka must not build a second generic memory framework in the interim.
- **R22. Consolidation:** The refactor must remove the prototype Workspace surface, converge the capability and machine-operation catalogs, use one internal recovery loop after the new recovery contracts stabilize, simplify public vocabulary, correct active documentation, and finish the approved capability-retention review. General large-module splitting remains on hold.
- **R23. Limits profiles:** Every Agent definition must carry a default limits profile for time, model calls, tokens, and cost. The authenticated owner owns these profiles. A stricter owner-owned profile applies to every Work Contract whose authority level is `external-write`, whatever the Agent's own profile says. A contract never runs with unlimited limits.
- **R24. Andon board:** The owner can see, in one bounded view outside the Chat surface, every open andon call and stop, every Work Contract waiting in `returned` or `blocked` with its queue age, and the class of service of each. The owner can resolve a stop from the board, and each resolution records a `warranted` verdict and when the owner first opened the item and when they acted on it.

### Key Flows

#### First run

1. The operator completes model and connection setup.
2. Jidoka creates or resumes Agent `jido`.
3. Jidoka creates or resumes its durable Workspace.
4. Jidoka creates or resumes its required home Chat according to OQ3.
5. Jidoka starts the default Bus before delegated work can run.
6. The product opens the main Agent Chat.

#### Direct work

1. The operator sends a request to an Agent in Chat.
2. Jidoka saves a default Work Contract in `accepted` state. The operator is the requester and delegator, the Agent is the assignee, the outcome is the request as written, and the done check is the operator's acceptance of the answer. The contract uses the Agent's effective grant and default limits profile, and reports to the source Chat.
3. Agent Operations execute the contract as its attempts.
4. The answer moves the contract to `returned`. It becomes `completed` when the operator accepts it.
5. If the Agent delegates part of the work, it creates child contracts under the delegated-work flow.

#### Delegated work

1. The operator prompts a Workspace-owning Agent in Chat.
2. The Agent decides whether it can do the work or must delegate it.
3. A parent creates a durable Work Contract before it sends a Bus notice.
4. The assigned Worker validates the authority grant and accepts or rejects the contract.
5. Agent Operations execute the accepted work, one at a time or as a candidate set.
6. The Worker saves its result and evidence, moves the contract to `returned`, then publishes a result notice.
7. The parent checks the return, selects a candidate when there is a set, accepts or returns the work for repair, and records the result in the source Chat with Level 2 detail.

#### Cross-Workspace work

1. An Agent needs help from an Agent in another Workspace.
2. The source Agent proposes a durable Work Contract with an artifact reference and reporting destination.
3. The default Bus sends the request to the main Agent.
4. The main Agent validates authority, becomes the delegator, and assigns the contract to the target Workspace owner.
5. The target Agent works inside its own Workspace and can delegate child contracts inside its subtree.
6. The target returns result and artifact references. It does not write into the source Workspace without a specific grant.

#### Promotion

1. The main Agent selects an existing Worker by stable ID.
2. Jidoka verifies that the Worker is active and not already Workspace-owning.
3. One resumable workflow saves the new parent, Workspace ownership, and promotion state across their owning contexts.
4. Jidoka provisions the durable file prefix and Chat boundary.
5. The Agent appears in Level 1 without a new identity.

### Acceptance Examples

- **AE1:** After onboarding, the operator lands in the main Agent Chat. The root Agent, Workspace, home Chat, and Bus have stable identities after an application restart.
- **AE2:** The main Agent creates a hidden Worker for one task. The Worker is absent from Level 1 and present in Debug details with one parent and one Work Contract.
- **AE3:** A child Agent tries to grant a capability that its parent did not grant. Jidoka rejects the contract before dispatch.
- **AE4:** A Worker creates an artifact. The artifact is saved under its nearest Workspace ancestor and the Work result contains a reference, not file bytes.
- **AE5:** A Workspace asks another Workspace for help. The source is the requester, the main Agent is the delegator, and the target Workspace owner is the assignee on one durable Work Contract. The target gets only the grant intersection allowed by the requester, main Agent, target, and human approval. Bus notices exist. No shared mutable Workspace is created.
- **AE6:** The main Agent promotes a Worker. Its Agent ID, prior operations, contracts, and evidence remain the same. It gains one Workspace and appears in Level 1.
- **AE7:** The application stops after it saves a Work Contract but before Bus delivery. Recovery finds the open contract and republishes it without creating a second contract.
- **AE8:** A user opens Work details from a Chat response. The user can see progress, approvals, evidence, sources, costs, and delegated work without opening Debug details.
- **AE9:** Debug details can inspect 100 Agents through a bounded or paged hierarchy. The primary UI does not render all Workers.
- **AE10:** A Workspace uses a VSM Cell. Normal Chat does not show VSM terms. Debug details show Cell ownership and runtime state.

### Success Criteria

- Chat is the completed-setup landing surface.
- Workspace ownership is the only primary visibility rule.
- Every non-root Agent has one valid parent and one effective authority grant.
- Every task, direct or delegated, has one durable Work Contract before execution.
- Every Work Contract has limits from its request or from a limits profile.
- The owner can see and resolve every open stop from the andon board without opening a Chat.
- Work Contracts and Agent Operations have separate types, stores, status, and tests.
- The default Bus can restart without losing the durable work authority.
- Desktop and Server pass focused schema, recovery, and lifecycle tests.
- The main UI remains bounded when the hierarchy contains at least 100 Agents.
- The old prototype Workspace and direct Session conversation surfaces are absent.
- Active product documents match the final contracts.

### Scope Boundaries

In scope:

- Agent hierarchy, parent authority, root invariants, promotion, and archive policy
- Durable Workspace ownership and target-specific file storage
- Durable Work Contracts and their link to Agent Operations
- One supervised default Jido Signal Bus and restart recovery
- Chat-first Workspace UI based on the design spike
- Jido skill package use by Workspace-owning Agents
- Jido Browser, Jido Connect, and catalog convergence
- Optional Jido VSM integration and Debug inspection
- Three levels of product disclosure
- Onboarding, migration, recovery, tests, vocabulary, and documentation
- The eight approved consolidation findings, except general module splitting

Out of scope:

- Jido HTN
- Tune integration before the new package is ready
- A Jido Memory replacement inside Jidoka
- Multi-user organization policy or shared tenant administration
- A user control named VSM, Bus, Work Contract, or Agent Operation
- User-managed extra Buses in this first refactor
- Advanced external filesystem mounts
- General large-module splitting
- A new runtime abstraction around Jido
- Commit, push, release, deployment, or destructive reset

### Key Decisions

- The stable main Agent ID remains `jido`.
- Workspace ownership replaces a stored visibility flag. The main Agent is the only authority that can grant or archive a Workspace.
- The authenticated owner controls the main Agent's maximum grant through the root Agent event stream. Owner changes are durable and audited. The main Agent cannot change this grant.
- A Worker is a normal Agent without a dedicated Workspace. It is not a second entity type.
- Hidden Workers are durable and inspectable.
- A Work Contract is the record for every piece of work: parent-to-child for delegated work, operator-to-Agent for direct work. An Agent Operation is one execution attempt and always belongs to one contract.
- The default Bus is a supervised Jido Signal Bus with a bounded in-memory record store. Durable Work Contracts, results, and evidence provide restart recovery.
- Jido can still host additional Buses for later advanced use. This refactor adds no user surface or second default Bus.
- Bus messages contain references and coordination data. Workspaces contain files.
- Promotion preserves Agent identity and makes Workspace ownership active.
- The normal product uses no corporate terminology.
- Jido skill rules govern Workspace-owning Agents. A Worker receives a narrow contract and narrow skills.
- VSM is optional and transparent.
- Jido Memory and Tune remain explicit future package dependencies.
- Existing schema changes stay forward-only. Jidoka will not add old-name aliases or a second runtime format.

### Rejected Alternatives

- **A stored `visible` flag:** Rejected because it can conflict with Workspace ownership.
- **A separate Worker resource or runtime:** Rejected because Worker is a role in the Agent tree.
- **A second organization or department entity:** Rejected because the Agent tree and Workspace ownership provide the needed structure.
- **Direct Session UI:** Rejected because Chat is the product conversation authority.
- **Shared live Workers:** Rejected because each live Agent must have one parent and one authority chain.
- **File data on the Bus:** Rejected because it weakens Workspace isolation and creates another file transport.
- **A durable Bus log as the work authority:** Rejected because Work Contracts already need durable domain state and the included Bus store does not survive a Bus or VM restart.
- **A second Jidoka memory framework:** Rejected because Jido Memory must be rebuilt for Jido v3.
- **A corporate organization UI:** Rejected because the user asked for a simple Chat product.
- **A broad module split now:** Rejected because the approved finding is on hold and the refactor already changes many contracts.

### Dependencies

- **P1 - Jido Core skill package support:** `Jido.AI.Skill` loads only the top-level `SKILL.md`. It does not load referenced files. A separate Jido Core plan must add safe, read-only loading for trusted resources inside a selected skill directory. It must not execute scripts.
- **P2 - Versioned Jido skill bundle:** The `agentjido/skills` repository has the complete Jido package with referenced methods and no build step. Jidoka needs a pinned, checksummed runtime copy or another versioned package artifact. A sync check must detect drift.
- **P3 - Jido VSM compatibility:** Add a Jido VSM dependency only after its selected revision is compatible with the Jido Core revision used by Jidoka.
- **P4 - Current packages:** Jido Core, Jido Chat, Jido Connect, Jido Workspace, and Jido Browser remain required package contracts.
- **P5 - Future packages:** Jido Memory v3 and Tune are future dependencies. They do not block the first refactor.

### Outstanding Questions

- **OQ1 - Main Agent reset retention. Blocking. Owner: product owner.** What does reset preserve? Recommended answer: keep Agent ID `jido`, child Agents, Workspaces, files, connections, approvals, and audit history; restore the packaged main Agent definition and runtime state; archive the old home Chat and create a new home Chat. Factory reset remains a separate host action. This answer controls U14 and the reset parts of R2 and R18.
- **OQ2 - Archive subtree and restore behavior. Blocking. Owner: product owner.** What happens to descendants when a non-root Agent is archived, and can the archive be restored? Recommended answer: archive the full subtree as one resumable workflow, stop runtime work, make its Workspaces and Chats read-only, and preserve all history. Make archive reversible only as an explicit main-Agent workflow. Restore the subtree, revalidate current authority, and do not restart old Work automatically. Do not silently reparent children because that changes authority. This answer controls U10 and part of R12.
- **OQ3 - Chat cardinality inside one Workspace. Blocking. Owner: product owner.** Does each Workspace have one required home Chat only, or one home Chat plus more peer Chats? Recommended answer: require one home Chat as the Level 1 entry point, keep the data model able to hold more Chats, and defer a peer-Chat browser until there is a user need. This answer controls U8, U9, U14, and the data migration for R1 and R18.
- **OQ4 - Multi-Agent participation in one Chat. Blocking. Owner: product owner.** Does a Chat have several real Jido Chat Agent bindings, as the mockup shows, or one owner binding with delegated results attributed in the transcript? Recommended answer: allow several real bindings for visible participants, but keep one Workspace owner as the default responder. A mention of another Workspace Agent proposes a root-routed Work Contract. The target binding publishes its attributed result only after that contract is accepted. This answer controls U8, U11, Chat recovery, mention behavior, and R1 and R19.
- **OQ5 - VSM role identity. Blocking. Owner: product owner.** Do package-internal S1, S2, S3, S3*, S4, and S5 roles each need a durable Jidoka Agent identity, or are they inspectable runtime roles inside one durable Cell Agent? Recommended answer: make the Cell root a normal durable hidden Jidoka Agent and treat its package-internal roles as derived runtime roles. They remain inspectable in Debug, but they are not promotable product Agents. This keeps Jido VSM ownership intact and avoids a second Cell lifecycle. This answer controls U13, U15, U16, and R16.

### Sources

- [Jidoka README](../../README.md)
- [Jidoka concepts](../inbox/CONCEPTS.md)
- [Module boundaries](../architecture/module-boundaries.md)
- [Onboarding architecture](../architecture/onboarding.md)
- [Chat component mockup](../design-spikes/chat-component-mockup.html)
- [Jido Signal Bus](../../../jido_core/jido/lib/jido/signal/bus.ex)
- [Jido skill loader](../../../jido_core/jido/lib/jido/ai/skill.ex)
- [Jido VSM README](../../../jido_workflow/jido_vsm/README.md)
- [Jido skill package shape](../../../../WorkTutor/kata/docs/reference/host-compatibility.md)
- [Paperclip source](https://github.com/PaperclipAI/paperclip)
- [Grok Bot announcement](https://x.ai/news/introducing-grok-bot)

## Planning Contract

### Product Contract Preservation

The plan restructures the approved vision into R1-R22 without a scope change. It corrects one earlier plan: the durable Work Contract is not Agent Operation. The five unanswered product choices remain visible as OQ1-OQ5. No technical default in this plan closes those choices.

**Revision 2026-11-20 (owner-approved scope change):** The owner settled the Jidoka Work System Work Contract v1 decisions WC1–WC9. This plan now applies them:

- a contract for all work, including a default contract for direct work (R7, KTD4, KTD5);
- candidate-set attempts (R8, KTD5, U4);
- the `returned` state, class of service, and andon events with `warranted` (U4);
- required limits from Agent-definition profiles, with a stricter `external-write` profile (R23, U4).

KTD5's earlier consequence, "Direct non-delegated work can still have no Work Contract", is reversed. OQ1–OQ5 are unchanged, and `artifact_readiness` stays `planning-blocked`.

**Revision 2026-11-20, re-cut (owner-approved scope change):** The owner settled the JWS product strategy (S1–S6) and working positions (P0–P6). This plan now:

- names U1–U6 and the new U17 as the executable frontier, because none of them depends on OQ1–OQ5; U7 follows when P1 and P2 are met;
- adds R24 and U17, an owner-only andon board outside the Chat shell, so the board does not wait on OQ3 or OQ4 through U11;
- records attention timestamps on andon events and reviews, for the JWS north-star measure (S6);
- applies JWS call vs stop and containment to U4 andon events (P1, P2.2).

Units U8–U16 stay in scope; each open question is answered when its first blocked unit comes up. The plan as a whole stays `planning-blocked`, because OQ1–OQ5 still control product behavior in U8–U16.

### Current System

- [`Jidoka.Agents`](../../lib/jidoka/agents.ex) owns Agent documents, events, projections, runtime intent, schedules, Agent Operations, archive, and permanent deletion. [`Jidoka.Agents.Agent`](../../lib/jidoka/agents/agent.ex) has no parent or authority-chain field.
- [`Jidoka.Runtime`](../../lib/jidoka/runtime.ex) is the only Jidoka boundary that controls Jido Agent lifecycle. [`Jidoka.Jido`](../../lib/jidoka/jido.ex) starts one application Jido instance.
- [`Jidoka.Chat`](../../lib/jidoka/chat.ex) already uses Jido Chat and durable Room, binding, and Room Message resources. It also uses Sessions for per-Agent model history.
- [`Jidoka.Sessions`](../../lib/jidoka/sessions.ex) stores durable model history and request recovery. The Agent workbench still exposes Session-based conversation controls.
- [`Jidoka.Workspaces`](../../lib/jidoka/workspaces.ex) is a thin runtime wrapper around `Jido.Workspace.open/1`. It has no durable Workspace ownership record. Current Desktop and Server configuration both use an in-memory Workspace adapter.
- [`Jidoka.Application`](../../lib/jidoka/application.ex) starts one Jido instance and separate Session, Chat, Run, and delivery coordinators. It does not start a Signal Bus.
- [`Jidoka.Capabilities.Catalog`](../../lib/jidoka/capabilities/catalog.ex) wraps Jido Catalog for trusted executable targets and manifests. [`JidokaOps.Catalog`](../../lib/jidoka_ops/catalog.ex) is a second registry for machine-operation handlers, surfaces, and policy.
- [`JidokaWeb.AgentWorkbenchLive`](../../lib/jidoka_web/live/agent_workbench_live.ex) is the primary product surface. It mixes Agent administration, Session conversation, execution, and a prototype Workspace panel.
- [`JidokaWeb.Router`](../../lib/jidoka_web/router.ex) has `/agents`, `/actions`, `/system`, `/settings`, and `/admin` routes. It has no completed-setup Chat route.
- [`Jidoka.Onboarding.AgentProvisioner`](../../lib/jidoka/onboarding/agent_provisioner.ex) already owns stable Agent ID `jido`. Onboarding already creates a Jido Chat room, but it does not create a durable Workspace.
- Jido Core `Jido.Signal.Bus` provides ordered, at-least-once local delivery, durable subscription cursors, and a bounded memory store. Its included store does not survive a Bus or VM restart.
- Jido Core `Jido.AI.Skill` reads only `SKILL.md`. The Jido work package needs referenced method files, so the current loader cannot run the complete work system.
- Jido VSM can attach and detach a Cell under an owner Agent. A Cell contains S1 operations and S2, S3, S3*, S4, and S5 roles. Jidoka does not yet store desired Cell intent or restore it.

### Target System

The target state keeps Stored, Derived, and Runtime data separate.

```text
Human operator
  -> Chat in active Workspace
     -> Workspace-owning Agent
        -> durable Work Contract
           -> default Jido Signal Bus notice
              -> Worker Agent
                 -> Agent Operation attempt
                 -> result + evidence + artifact references
        -> durable Chat reply and Level 2 Work details

Debug details
  -> full Agent tree
  -> hidden Workers
  -> Work Contracts and Agent Operations
  -> Bus delivery and recovery state
  -> optional VSM Cell state
```

The main Agent remains the tree root. An Agent becomes visible only when it owns an active Workspace. Each Worker keeps one parent and receives a subset of the parent's effective authority. Cross-Workspace work always goes through a Work Contract and the default Bus.

### Key Technical Decisions

#### KTD1 - Store the rooted hierarchy in the Agent event model

- **Decision:** Add parent and authority-change events to `Jidoka.Agents`. Root Agent `jido` has no parent. Every other active Agent has one parent. Validate no cycles and no authority expansion in the same durable command that changes the projection.
- **Reason:** Agent identity and desired runtime intent already belong to `Jidoka.Agents`. A separate organization model would duplicate identity and archive state.
- **Rejected alternative:** Store parent links only inside the Agent definition. That would mix behavior with organization state and make reparenting a definition revision.
- **Consequences:** Store, replay, views, audit, archive, migration, and contract tests change for both storage targets.
- **Governs:** R2, R3, R10-R12; U2, U6, U9, U10, U14.

#### KTD2 - Make Workspace ownership the visibility invariant

- **Decision:** Add one durable Workspace record per visible Agent. Enforce one active Workspace per Agent and one owner per Workspace. Only `jido` can grant or archive Workspace ownership. A non-root Workspace owner must be a direct child of `jido`. Derive `primary_visible?` from the joined Workspace state. Do not add a visibility field to Agent.
- **Reason:** The user selected Workspace ownership as the defining feature of a significant Agent.
- **Rejected alternative:** Keep visibility as mutable Agent metadata. That can disagree with file, Chat, and authority boundaries.
- **Consequences:** `Jidoka.Workspaces` becomes a durable product context, while each `Jido.Workspace` handle remains transient and rebuildable. `Jidoka.Workspaces` owns the visible-Agent query. `Jidoka.Agents` does not depend on Workspaces or add Workspace state to its Stored, Derived, or Runtime views. The top-level product API composes the two contexts.
- **Governs:** R4-R6, R11, R13, R18-R20; U3, U8, U9, U11.

#### KTD3 - Use target-backed durable file prefixes

- **Decision:** Desktop Workspaces use a local adapter below the selected Jidoka data root. Server Workspaces use the selected object-backed adapter and an immutable per-Workspace prefix. In-memory Workspace storage remains available only in tests.
- **Reason:** A visible Agent's files and artifacts must survive process and VM restart.
- **Rejected alternative:** Store file bytes in Ash tables or on the Bus. Both options duplicate Jido Workspace and weaken file isolation.
- **Consequences:** Storage configuration, backup, archive, and test fixtures must include Workspace file roots. Advanced mounts stay out of the first refactor.
- **Governs:** R5, R6, R19-R21; U3, U8, U10, U14.

#### KTD4 - Add `Jidoka.Work` as the durable delegation boundary

- **Decision:** Add a `Jidoka.Work` context that owns Work Contract validation, persistence, state transitions, evidence rules, reporting destinations, and recovery queries. It depends on public Agent and Workspace APIs, but it does not depend on Chat or JidokaOps. It accepts Agent and Workspace IDs as strings and returns process-neutral public values. An assigned delegated contract always has a delegator and assignee in a direct parent-child relationship. A direct contract has the requesting operator as requester and delegator and the asked Agent as assignee. It needs no parent-child check because nothing is delegated. A proposed cross-Workspace contract can have a separate requester until the main Agent accepts delegation. Chat can depend on Work and owns transcript publication from a typed reporting reference.
- **Reason:** Work has different identity, retention, and completion rules from one runtime attempt. Under JWS, every piece of work, direct or delegated, is measured in the same flow data.
- **Rejected alternative:** Rename Agent Operation to Work Contract. That loses parent intent, done checks, evidence requirements, and multi-attempt recovery.
- **Consequences:** The new context needs resources for both PostgreSQL and SQLite, public APIs, audit fields, handoff state, and boundary tests. This dependency direction prevents a Chat and Work cycle.
- **Governs:** R7-R9, R13, R19, R20; U4, U5, U6, U8, U11, U15.

#### KTD5 - Keep Agent Operation as one execution attempt

- **Decision:** A Work Contract can link to zero or more Agent Operations. Every Agent Operation links to exactly one Work Contract. The current Agent Operation ID stays equal to the Jido Turn ID. Retry creates a new attempt under the same Work Contract and a new idempotency key. Each retry records what changed since the last attempt. A contract in candidate-set mode can run several attempts at once. Each candidate records how it differs from the others, and they all share the contract's limits.
- **Reason:** This keeps Jido execution recovery separate from business-level delegation and result acceptance.
- **Rejected alternative:** Reuse one Agent Operation across retries. That would change the current Jido Turn contract and hide attempt history.
- **Rejected alternative (revised 2026-11-20):** Let direct work run without a Work Contract. JWS decision WC5 requires a contract for all work so that direct and delegated work produce the same flow and andon data.
- **Consequences:** Existing Operation callers need a required Work Contract reference. Direct requests get the default contract described in the Direct work flow. Attempt links must allow more than one open attempt per contract.
- **Governs:** R7, R8, R20, R23; U4, U6, U8, U11, U15.

#### KTD6 - Use the default Bus as a coordination channel, not durable authority

- **Decision:** Start exactly one named `Jido.Signal.Bus` after `Jidoka.Jido`. Give every Agent its stable name through trusted runtime context. Use its bounded memory store and durable subscriptions while the Bus is alive. Save the Work Contract before publish. A recovery coordinator republishes open work after Bus or VM restart. Consumers settle durable state before they acknowledge delivery.
- **Reason:** Jido Core already provides ordered, at-least-once local delivery. Work Contracts provide the restart-safe domain record.
- **Rejected alternative:** Add a second Bus store in Jidoka. This adds maintenance and duplicates Work persistence without a proven need.
- **Consequences:** Current architecture rules that ban a Bus child must change. Every Bus consumer must be idempotent. Bus diagnostics are Debug-only.
- **Governs:** R9, R19, R20; U5, U6, U8, U11, U15.

#### KTD7 - Treat the Workspace Agent as the Chat owner

- **Decision:** A Workspace-owning Agent is the normal Chat owner and default target. Jido Chat remains the transcript authority. Sessions remain private per-Agent model history. Mentions or delegation to another Workspace propose root-routed Work Contracts; they do not create shared file ownership. OQ4 decides whether the target also becomes a real Room binding or only an attributed Work-result author.
- **Reason:** This joins the Chat-first decision with the later decision that Workspace ownership defines visible Agents.
- **Rejected alternative:** Keep a separate Agent workbench and independent Chat browser. That creates two product centers.
- **Consequences:** The final Room cardinality and migration wait for OQ3. The design spike becomes the UI baseline, but its Agent list must follow Workspace ownership.
- **Governs:** R1, R4, R13, R18, R19; U8, U9, U11, U14.

#### KTD8 - Model a Worker as a normal child Agent

- **Decision:** Instantiate packaged definitions or validated LLM-generated definitions through the existing Agent document path. The live Agent stores its own copied definition and one parent. It gets no Workspace unless the main Agent creates one or promotes it.
- **Reason:** Jido already has the correct durable runtime entity. A new Worker type would create a second lifecycle.
- **Rejected alternative:** Share one live library Worker among parents. This makes authority, Workspace access, and result ownership ambiguous.
- **Consequences:** Packaged definitions remain reusable library entries. A generated definition can be one-use. Saving generated definitions into a reusable library is deferred.
- **Governs:** R3, R6, R10, R11, R14; U6, U7, U9.

#### KTD9 - Validate authority at creation, acceptance, and execution

- **Decision:** Save the main Agent's versioned maximum grant in the root Agent event stream. Only a transport-neutral `Jidoka` command with an authenticated owner scope can append a root authority event. Do not expose that command to an Agent principal. Save child grants as portable Agent event data. Every child or Work grant records the root authority version used for validation. Lock or compare the root stream version in the same Agent Store transaction as a child grant change. Fail and retry when the root version changed. Validate the subset when a child is created, when a Work Contract is accepted, and before a protected tool or connection runs. A root-grant revocation blocks new affected work and pauses open affected work for owner review. It cannot undo an external effect that already completed.
- **Reason:** Narrow authority is a product rule and a security boundary. One validation point cannot cover later policy or parent changes.
- **Rejected alternative:** Trust the prompt to preserve authority. Prompt text is not an authorization control.
- **Consequences:** Onboarding needs a conservative default root authority event. Root changes need owner identity, explicit confirmation, audit, and a new root stream version. All authority mutations contend on the root stream, which gives one concurrency boundary. Jido Connect credential leases, JidokaOps policy, capability selection, and artifact access must use the same effective grant.
- **Governs:** R3, R6, R7, R10, R19; U2, U4, U6, U12.

#### KTD10 - Consume the complete Jido skill as a pinned runtime asset

- **Decision:** After P1, place a pinned and checksummed copy of the full Jido skill directory in Jidoka's trusted packaged skill root. Add a deterministic sync or drift check. Workspace-owning Agents receive that ToolSource. Workers receive only their Work Contract and selected specialist skills.
- **Reason:** The Jido package has references and methods that the current top-level loader cannot load. Copying only `SKILL.md` changes its behavior.
- **Rejected alternative:** Reimplement the work rules as Jidoka prompts. That creates a fork of the Jido Work System.
- **Consequences:** P1 needs its own Jido Core plan and release. Jidoka must record the source revision and update it intentionally.
- **Governs:** R14, R15, R21; U7, U12, U13.

#### KTD11 - Keep package ownership explicit

- **Decision:** Jido Core owns Agent lifecycle, Signals, Bus, Flows, and checkpoints. Jido Chat owns Rooms and messages. Jido Connect owns MCP and service connectors. Jido Workspace owns file and shell behavior. Jido Browser owns web search and retrieval. Jido VSM owns Cell runtime. Jidoka owns product identity, durable intent, policy, audit, UI, and recovery orchestration.
- **Reason:** The user wants Jidoka to dogfood the ecosystem and avoid local copies of package behavior.
- **Rejected alternative:** Add Jidoka adapters that hide Jido behind speculative ports. Jido is the required engine.
- **Consequences:** A reusable missing feature must be fixed in its package before Jidoka adds product wiring.
- **Governs:** R9, R14-R16, R21, R22; U5, U7, U12, U13, U15.

#### KTD12 - Make VSM desired state durable and its runtime rebuildable after OQ5

- **Decision:** Subject to OQ5, represent each Cell root as a normal hidden Jidoka Agent whose parent is the Workspace owner and whose trusted module-backed definition is a Jido VSM Cell. Save optional Cell attachment intent under the owning Workspace. Extend `Jidoka.Runtime` with narrow Cell attach and detach operations; no other Jidoka module can call `Jido.VSM.Cell.attach/5` or `detach/3`. Under the recommended OQ5 answer, package-internal S1, S2, S3, S3*, S4, and S5 roles remain derived runtime roles inside the Cell definition. They are inspectable under the Cell in Debug, but they are not separate durable Jidoka Agents and cannot be promoted. Keep VSM words out of Level 1 and Level 2.
- **Reason:** Jido VSM runtime ownership is local. Jidoka needs durable intent if a Cell must return after restart.
- **Rejected alternative:** Store VSM runtime PIDs or live topology as product state. Runtime state is not durable authority.
- **Consequences:** U13 cannot start before OQ5. Under the recommended answer, the first integration supports zero or one Cell intent per Workspace. The Cell root follows the normal Agent parent, authority, archive, and operation rules. Runtime remains the only Jido lifecycle boundary. Automatic selection policy can evolve without a user VSM control.
- **Governs:** R16, R20; U13, U15.

#### KTD13 - Use three bounded UI projections

- **Decision:** Level 1 queries only active Workspace owners and current Chat data. Level 2 queries Work summaries by the open Chat or message. Level 3 uses bounded or paged hierarchy and runtime queries. No screen loads the full Agent population by default.
- **Reason:** OTP can host many Agents, but rendering all of them is not a good user experience.
- **Rejected alternative:** A global expert mode. It makes every screen more complex and still lacks work-local context.
- **Consequences:** New query APIs need stable cursors or limits. LiveView streams must be used for growing collections.
- **Governs:** R13, R17, R20; U8, U11, U16.

#### KTD14 - Converge catalogs by ownership, not by flattening all data

- **Decision:** Keep `Jidoka.Capabilities.Catalog` as the one executable Jido Catalog and manifest source. Make JidokaOps a surface and policy projection over canonical entries. Adapt Jido Connect catalog items into capability manifests only when they are executable Agent tools. Keep reusable Agent definitions as a library view, not a second live-Agent registry.
- **Reason:** The current catalogs duplicate discovery and handler metadata, but they have different presentation needs.
- **Rejected alternative:** Merge every Connect item, Agent definition, UI action, and machine operation into one untyped list.
- **Consequences:** Handler registration occurs once. Surface authorization remains explicit. Jido Connect remains the upstream service catalog.
- **Governs:** R10, R15, R22; U6, U12, U16.

#### KTD15 - Use expand, migrate, and contract across the refactor

- **Decision:** Add hierarchy, Workspace, Work, and Bus contracts before moving UI callers. Migrate onboarding and Chat next. Remove direct Session UI, prototype Workspace state, duplicate catalogs, public permanent deletion, and old words only after their consumers move.
- **Reason:** The work changes durable data, public APIs, OTP startup, and the main UI. A one-step replacement would make recovery and review unsafe.
- **Rejected alternative:** Rewrite the Agent workbench in place before the domain model exists.
- **Consequences:** Intermediate units must keep tests valid. The final contract unit removes old paths and updates documents.
- **Governs:** R1-R24; U1-U17.

#### KTD16 - Route cross-Workspace requests through the main Agent

- **Decision:** A source Workspace Agent can propose a durable Work Contract, but it cannot directly delegate to a sibling. The default Bus sends the proposal to `jido`. The main Agent validates the requester, target, grant, and approval state, then becomes the delegator and assigns the target Workspace owner. The assigned grant is the permitted intersection of the requester's effective grant, the main Agent's current maximum grant, the target Agent's accepted grant, and any human approval limit. The target can create child contracts in its own subtree.
- **Reason:** Work Contract authority stays parent-to-child, while all cross-Workspace work still uses the global Bus.
- **Rejected alternative:** Let sibling Agents delegate directly. That has no parent grant from which to derive authority and weakens the root's ultimate authority.
- **Consequences:** Work Contract needs separate requester, delegator, and assignee fields. A human must change the requester grant or approve a specific wider grant before work can exceed the current requester grant. Root routing must be programmatic and idempotent so that the main model is not a throughput bottleneck.
- **Governs:** R3, R7, R9, R19; U4-U6, U8, U11.

#### KTD17 - Own cross-context Agent changes in one workflow boundary

- **Decision:** Add `Jidoka.AgentWorkflows` as a workflow boundary. It owns resumable promotion, archive, and reset progress. It can call only public Agents, Workspaces, Work, Chat, Sessions, Ingress, Runs, Capabilities, and Storage APIs. The root `Jidoka` API delegates commands and reads to it. Product contexts do not depend on it.
- **Reason:** Promotion, archive, and reset cross several durable contexts and file storage. No one product context can own the workflow without a dependency cycle.
- **Rejected alternative:** Store workflow progress in the root `Jidoka` facade or in `Jidoka.Agents`. The facade must not own persistence, and Agents must not depend on Chat or Workspaces.
- **Consequences:** Add a compile-time boundary, one transition resource with a typed operation and state, a recovery coordinator, and public process-neutral values. `Jidoka.Application` starts its coordinator. U15 can later reuse the private recovery-loop engine without moving workflow ownership.
- **Governs:** R2, R11, R12, R18, R20; U9, U10, U14, U15.

### System Boundaries and Change Surface

| Surface | Current contract | Planned change | Compatibility or risk |
| --- | --- | --- | --- |
| `Jidoka.Agents` | Agent document, event stream, projection, schedules, Operation, archive, deletion | Add root, parent, authority, reparent, and promotion-safe commands | Cycle, authority, and event replay rules must match in PostgreSQL and SQLite |
| `Jidoka.Workspaces` | Transient Jido Workspace wrapper | Own durable Workspace identity, main-Agent-controlled ownership, visible-Agent query, storage locator, state, and handle rebuild | File paths and archive retention become durable product data; Agents must not depend back on Workspaces |
| `Jidoka.Work` | Does not exist | Own Work Contracts, attempt links, status, evidence, reporting references, handoff state, and recovery queries | It can depend on Agents and Workspaces, but not Chat; it must not absorb Agent Operation |
| `Jidoka.Runtime` | Sole Jido Agent lifecycle boundary | Stay the sole lifecycle boundary; receive hierarchy-safe derived Agents; add narrow VSM Cell attach and detach operations for derived Cell Agents | No Bus, Chat, or Workspace lifecycle moves into Runtime; no other module calls Jido VSM lifecycle APIs |
| `Jidoka.Jido` and application supervision | One Jido instance, no Bus | Start one named default Bus after Jido and before work recovery | `:rest_for_one` order must not cause duplicate delivery or stale subscribers |
| `Jidoka.Chat` | Durable Rooms and messages with Session bindings | Become the only user conversation contract and link Chats to Workspace context | OQ3 controls cardinality and existing Room migration |
| Root `Jidoka` API | Transport-neutral public delegates and cross-context deletion workflow | Compose promotion, archive, reset, and visible-Agent queries across context APIs | Keep Ash Resources, Stores, and runtime handles behind their owning contexts |
| `Jidoka.Sessions` | Public and UI-visible conversation history | Remain internal per-Agent model history behind Chat | Direct UI and excess root delegates must leave after migration |
| `Jidoka.AgentWorkflows` | Does not exist | Own durable promotion, archive, and reset transitions across public context APIs | Product contexts must not depend on it; it must not call Stores or Runtime directly |
| `Jidoka.Capabilities` | Canonical Jido Catalog plus library projection | Own one executable catalog, skill assets, profiles, and manifests | Preserve stable catalog keys and versions |
| `JidokaOps` | Separate machine-operation catalog | Become surface, policy, and dispatch projection | MCP and Jido Action exposure must keep current authorization |
| Jido Connect | Tool and service catalog | Own MCP and external connector execution and credential leases | Jidoka keeps durable connection policy, secrets, and audit |
| Jido Browser | Already a dependency | Become the standard web-search and retrieval capability | Browser access must follow Work Contract authority and evidence rules |
| Jido VSM | Not a Jidoka dependency | Add optional Cell runtime behind durable Workspace intent | Revision compatibility and restart behavior need focused tests |
| Jidoka Web | Agent workbench is primary | Add Chat and Workspace shell with Level 1-3 disclosure | Must follow Phoenix, HEEx, LiveView stream, and accessibility rules |
| Onboarding | Creates first Agent and Chat | Also creates root Workspace and lands in Chat | Must remain resumable and idempotent |
| Storage and migrations | Compile-selected PostgreSQL or SQLite | Add matching hierarchy, Workspace, Work, and optional VSM schemas | Migration and snapshot drift must pass for both targets |
| Recovery | Separate context coordinators | Add Work and Bus recovery, then extract one internal loop | Do not merge context-specific settlement rules |
| Documentation | Describes the current Agent server | Describe the Chat-first hierarchy and package ownership | Update active docs only after final contracts settle |

### Implementation Units

#### U1 - Complete the capability-retention baseline

- **Outcome:** One evidence matrix classifies current product capabilities as Level 1, Level 2, Debug, internal, development-only, remove, or deferred. It maps every earlier approved plan into this plan.
- **Requirements:** R13, R17, R22.
- **Dependencies:** None.
- **Affected surfaces:** Root `Jidoka` exports, router, application children, durable resources, `Jidoka.Inference`, `Jidoka.Ingress`, `Jidoka.Runs`, Sessions, Action workbench, System, Admin, and the eight earlier plan files.
- **Implementation direction:** Execute the approved retention review. Treat Chat, Agent, Workspace, Work, Approval, and Settings as product capabilities. Treat Sessions, Runtime, Agent Operations, schedules, and recovery as internal. Put Worker hierarchy and raw runtime state in Debug. Mark direct Session UI, prototype Workspace state, and permanent deletion UI for removal. Decide the remaining readiness and manual Inbox surfaces from real callers and package obligations.
- **Test scenarios:** Each public route and root delegate has one selected class. Each Remove item names data and caller impact. No settled vision item is reopened.
- **Verification:** Run the searches in [the retention review plan](./2026-11-14-1625-capability-retention-review-plan.md), inspect `mix xref` output, and review the matrix against R1-R24.
- **Completion signal:** No current capability lacks a class, owner, and follow-up unit.

#### U2 - Add the root hierarchy and authority invariant

- **Outcome:** Agent `jido` is the only root. Every other active Agent has one parent. Parent and authority changes are durable, replayable, cycle-safe, and equal across storage targets.
- **Requirements:** R2, R3, R10, R20.
- **Dependencies:** None.
- **Affected surfaces:** `Jidoka.Agents`, Agent event and projection resources, Stored and public Agent views, Store, replay, lowerer, authenticated root `Jidoka` commands, onboarding provisioner, audit, schema snapshots, and Agent contract tests.
- **Implementation direction:** Add parent and portable grant data to the Stored view and Agent events. Keep them out of Runtime observations. Add commands for child creation, authority change, and reparent. Reserve nil parent for `jido`. Save the root maximum grant and its policy version in the root Agent stream. Seed a conservative root authority event during onboarding. Require authenticated owner scope and confirmation at the root `Jidoka` command. Do not register that mutation for Agent principals. Every authority mutation must compare the expected root authority version while the Agent Store transaction locks the root and affected Agent streams. Reject or retry on a stale root version. Reject root archive and root permanent deletion before side effects. Validate parent existence, cycles, and grant subset in the same Store transaction. Recheck open Work after root revocation. Migrate existing non-root active Agents as direct children of `jido` unless a later data inventory finds an explicit relationship.
- **Test scenarios:** Root creation and replay; owner grant change; Agent attempt to change root grant; concurrent owner revocation and child creation; stale root authority version; grant revocation with open Work; non-root without parent; missing parent; self-parent; deep cycle; concurrent reparent; authority expansion; stale stream version; root archive and deletion rejection; PostgreSQL and SQLite parity.
- **Verification:** Run focused Agent, replay, Store contract, deletion, onboarding, schema, and boundary tests for both targets.
- **Completion signal:** The public Agent view can return a valid rooted tree without reading Runtime state.

#### U3 - Make Workspace ownership durable and file storage persistent

- **Outcome:** Each visible Agent owns one active durable Workspace. Workspace handles reopen from durable intent. Hidden Workers derive scoped access from their nearest Workspace ancestor.
- **Requirements:** R4-R6, R11, R18-R20.
- **Dependencies:** U2.
- **Affected surfaces:** `Jidoka.Workspaces`, `Jidoka.Storage.Filesystems`, target configuration, backup and release audit, onboarding, Agent joined view, new Workspace resources, migrations, and Workspace tests.
- **Implementation direction:** Add a durable Workspace resource with string ID, owner Agent ID, lifecycle state, storage locator, immutable prefix, and timestamps. Enforce unique active owner. Accept create and archive commands only from the main Agent authority. Require each non-root owner to be a direct child of `jido`. Add parent-walk logic that returns the nearest active Workspace and a path policy for Workers. Use a Local adapter below the Desktop data root and the selected object adapter for Server. Keep `Jido.Workspace` handles transient. Let `Jidoka.Workspaces` list visible Agent IDs, and let the top-level product API join them to public Agent views. Create a root Workspace idempotently during onboarding. Create Workspaces for current user-visible Agents during migration only after the retention inventory confirms them.
- **Test scenarios:** Root Workspace resume; duplicate owner; archived owner; nearest ancestor; access above prefix; cross-Workspace path; restart; backup inclusion; Desktop local files; Server object prefix; test-only memory adapter.
- **Verification:** Run Workspace, storage, backup, release audit, onboarding, schema, and target-specific lifecycle tests.
- **Completion signal:** Restarted Jidoka can reopen each active Workspace and derive primary-visible Agents without a visibility flag.

#### U4 - Add the durable Work Contract

- **Outcome:** `Jidoka.Work` can create, accept, run, return, complete, fail, cancel, and inspect one durable Work Contract for direct or delegated work. It keeps goal, scope, grant, result contract, done check, evidence rules, limits, class of service, reporting destination, attempt links, and andon events.
- **Requirements:** R7, R8, R13, R19, R20, R23.
- **Dependencies:** U2, U3.
- **Affected surfaces:** New Work boundary and Ash resources, public Jidoka API, a required Agent Operation reference to its Work Contract, approval and evidence values, limits profiles on Agent definitions, migrations, schema snapshots, and focused contract tests.
- **Implementation direction:** Use the JWS Work Contract v1 state machine: proposed, accepted, active, blocked, returned, completed, failed, and canceled. `returned` holds a claimed result until the delegator accepts it, so review queue age can be measured. Save requester, delegator, and assignee principals, source Workspace, a typed but opaque reporting reference, authority grant, root authority version, expected result, done check, evidence policy, standard-work reference, class of service (`expedite`, `fixed-date`, `standard`, `intangible`), optional cost of delay and needed-by date, required limits, attempt mode (`single` or `set`) with set size, variation, and selection, idempotency key, handoff state, and timestamps for every transition. Fill missing limits from the assignee's Agent-definition profile, and apply the stricter owner profile when the authority level is `external-write`. Create direct contracts in `accepted` with the defaults in the Direct work flow. Save an andon event for every anomaly: every move to `blocked` or `failed`, every failed check, and every automatic recovery. Each event has an action (`call`, which signals and continues and is allowed only for reversible work inside limits, or `stop`, which blocks), a reason (including `recovery` for automatic containment such as a supervised restart), detail, standard-work reference, timing, resolution, the time the owner first opened it and the time they acted on it, and a `warranted` value that the delegator sets at resolution (default `unknown`). A repeat of the same recovery cause within the limits profile's window becomes a `stop` and opens a root-cause Work Contract linked to those events. For a candidate set, allow several open attempts, close the set when every candidate has returned or the shared limits run out, then let the delegator select one candidate before acceptance. A normal parent can propose and assign in one command. A sibling request stays proposed until `jido` accepts delegation and assigns its direct child. Validate the assigned parent-child relationship and calculate the grant intersection from requester, root, target, and human approval through public Agent and Workspace APIs. Revalidate the root version and effective grant before protected execution. Link attempts by Agent Operation ID. Save result and artifact references before terminal completion. Let Chat publish the durable transcript result and then mark the Work handoff complete. Use optimistic concurrency and idempotent commands.
- **Test scenarios:** Duplicate create; invalid assignee; sibling direct delegation rejection; root-routed sibling proposal; proxy escalation rejection; authority intersection; root grant revocation; stale root version before execution; accepted twice; completion without done evidence; retry with a new Operation; cancel during active attempt; concurrent terminal writes; artifact reference outside grant; restart listing; direct Chat request creates one accepted default contract; Agent Operation without a contract rejected; missing limits filled from profile; `external-write` contract uses the stricter profile; completion without passing through `returned` rejected; retry without a recorded change rejected; candidate set closes after all candidates return; candidate set closes when shared limits run out and records a `limit` andon event; selection required before set acceptance; andon event written on block, failure, and failed check; `warranted` set at resolution; automatic recovery writes a `call` with reason `recovery`; repeated same-cause recovery becomes a `stop` and opens one linked root-cause contract; a `call` on irreversible work rejected.
- **Verification:** Run new Work contract tests, existing Agent Operation tests, both schema targets, boundary checks, and public API tests.
- **Completion signal:** Direct and delegated work can survive restart without any Bus record or live Agent process, and every Agent Operation traces to one Work Contract.

#### U5 - Start the default Bus and recover open Work

- **Outcome:** One supervised default Jido Signal Bus routes Work notices. Work recovery republishes saved open contracts after Bus or VM restart without duplicate Work Contracts.
- **Requirements:** R9, R19, R20.
- **Dependencies:** U4.
- **Affected surfaces:** `Jidoka.Application`, default Bus naming, Work publisher and consumer code, Work recovery coordinator, health and Debug snapshots, application tests, and architecture rules.
- **Implementation direction:** Start the Bus after `Jidoka.Jido` and before Work recovery. Use `jido: Jidoka.Jido` and a bounded memory store. Add the stable Bus name to trusted Agent runtime context. Define versioned Signal types for request, offer, status, result, and cancel notices. Route cross-Workspace requests to the main Agent subscription. Put only IDs, status, grants, and references in Signal data. Save before publish. Use stable durable subscription IDs while the Bus is alive. Acknowledge only after Work state is saved. On restart, query open contracts and publish idempotent notices. Do not add a Jidoka Bus store or a second default Bus.
- **Test scenarios:** One Bus child; publish after durable save; subscriber restart; Bus restart; VM-style recovery; duplicate notice; stale result; ack before save rejection; full memory store; no file bytes; application child order.
- **Verification:** Run application supervision, Work recovery, Bus integration, and `mix jido_v3.recovery` tests for both targets.
- **Completion signal:** A saved contract reaches its assigned Agent after a forced Bus restart and reaches one terminal durable state.

#### U6 - Create and delegate to child Agents

- **Outcome:** The main Agent and an authorized child can create one child Agent from a packaged or generated definition, assign narrow authority, and delegate Work to it.
- **Requirements:** R3, R6-R10, R14, R19, R23.
- **Dependencies:** U2, U4, U5.
- **Affected surfaces:** Agent document validation, `Jidoka.Capabilities.AgentDocuments`, BotBuilder replacement or narrowing, root Agent tools, Work acceptance, Runtime derivation, audit, and Agent creation tests.
- **Implementation direction:** Add one trusted creation command. Accept either an exact library reference or a validated portable Agent document. Never create atoms from generated input. Copy the selected definition into the child Agent. Save parent and grant with creation. Default to no Workspace. Give each Worker only the nearest Workspace scope, Work Contract, and selected specialist ToolSources. Use the default Bus for delegation. Do not save a generated definition into the reusable library in this unit.
- **Test scenarios:** Packaged definition; generated valid definition; unknown capability; generated module or atom injection; parent without grant; deep child creation; duplicate idempotency key; no Workspace by default; one parent only.
- **Verification:** Run Agent document, codec, selection, child creation, Work acceptance, Runtime boundary, and security tests.
- **Completion signal:** A child Agent can complete one Work Contract and report evidence without appearing in Level 1.

#### U7 - Package and apply the Jido Work System

- **Outcome:** The main Agent and every Workspace-owning Agent can load the complete pinned Jido skill package. Workers do not receive it by default.
- **Requirements:** R14, R15, R21.
- **Dependencies:** U6, P1, P2.
- **Affected surfaces:** Jido Core skill resource contract in its own repository, Jidoka packaged skills, capability discovery, Agent ToolSources, provenance manifest, release packaging, and skill integration tests.
- **Implementation direction:** Complete a separate P1 plan in Jido Core. Then copy the full `skills/jido/` directory as a versioned runtime asset. Record source URL, revision, and checksum. Add a safe update and drift check. Allow read-only references below the selected skill root. Reject traversal, symlinks outside the root, scripts, and unknown files. Attach the ToolSource only when an Agent owns an active Workspace.
- **Test scenarios:** Complete method load; missing reference; traversal; out-of-root symlink; script request; checksum drift; hidden Worker source list; promotion adds the skill; archive removes runtime access.
- **Verification:** Run the owning Jido Core package gate, the upstream Jido package validator, Jidoka capability tests, release asset tests, and Agent ToolSource tests.
- **Completion signal:** A Workspace-owning Agent can follow a referenced Jido method from the packaged asset with no Jidoka prompt fork.

#### U8 - Build the Chat-first Workspace surface and onboarding handoff

- **Outcome:** Completed setup opens the main Agent Chat. The product uses one Chat and Workspace shell based on the design spike. Sessions no longer appear as user conversations.
- **Requirements:** R1, R4, R13, R17-R19.
- **Dependencies:** U3, U4, U5, OQ3, OQ4.
- **Affected surfaces:** `Jidoka.Chat`, Room and binding resources, Workspace association, router, new Chat LiveView or replacement shell, onboarding, Agent workbench, Session UI, attachments, artifact panel, and LiveView tests.
- **Implementation direction:** Apply the OQ3 and OQ4 answers. Keep Jido Chat as transcript authority. Link each user-facing Chat to one Workspace context. Use the design spike for the main layout, composer, queue, cancellation, mentions, approvals, sources, activity, and artifact panel. Use LiveView streams and stable DOM IDs. Route mentions of another Workspace Agent to a durable Work proposal, through the main Agent, and then to the target. Do not grant shared file access. If OQ4 selects real participant bindings, bind the target only through this accepted Work path and keep the Workspace owner as the default responder. Store attachments in the Workspace and messages as references. Remove direct Session selection and transcript state from the Agent workbench. Make onboarding create or resume root Workspace and Chat before redirect.
- **Test scenarios:** First handoff; direct Chat; mention and cross-Workspace Work; queued message; cancel; attachment; artifact preview; source disclosure; loading, empty, error, retry, mobile, keyboard, and screen-reader states; restart resume.
- **Verification:** Run Chat, Session handoff, onboarding, router, and new LiveView tests. Inspect desktop and mobile layouts against the design spike.
- **Completion signal:** A user can complete normal work without visiting `/agents`, `/actions`, `/system`, or a Session UI.

#### U9 - Promote a Worker without changing identity

- **Outcome:** `Jidoka.AgentWorkflows` owns a durable transition state machine, and the main Agent can use it to promote a Worker into a direct child with an active Workspace and Chat boundary. Prior history remains linked to the same Agent ID.
- **Requirements:** R4, R11, R14, R18.
- **Dependencies:** U6, U7, U8.
- **Affected surfaces:** `Jidoka.AgentWorkflows`, Agent reparent command, Workspace creation, Chat creation or link, Work reporting destinations, ToolSources, audit, UI navigation, and promotion tests.
- **Implementation direction:** Expose one transport-neutral promotion command from the top-level `Jidoka` API and delegate it to `Jidoka.AgentWorkflows`. Save typed promotion progress in its transition resource. Lock the Agent and affected parent streams through public Agent commands. Reject root, archived, already Workspace-owning, or active-conflict cases. Reparent to `jido`, preserve or narrow the effective grant, create the Workspace and required Chat idempotently, and add the full Jido skill. Resume from the saved step because Agent events, Workspace files, and Chat cannot share one transaction. Do not let the workflow call another context's Store or Runtime directly. Do not copy or reset Agent identity, operations, contracts, or evidence.
- **Test scenarios:** Successful promotion; duplicate request; reparent race; file provisioning failure and resume; Chat failure and resume; preserved history; prior parent sees completed result; promoted Agent appears once.
- **Verification:** Run promotion, Agent replay, Workspace, Chat, Work, and LiveView tests on both targets.
- **Completion signal:** The reusable Agent transition boundary is active, and the same Agent ID moves from Debug-only to Level 1 with one Workspace and no lost history.

#### U10 - Archive an Agent subtree and remove permanent deletion from the product

- **Outcome:** Non-root archive and any allowed restore follow the OQ2 policy, stop new work safely, preserve all history, and remove permanent deletion from user and machine product surfaces.
- **Requirements:** R2, R12, R20, R22.
- **Dependencies:** U2, U3, U4, U8, U9, OQ2.
- **Affected surfaces:** `Jidoka.AgentWorkflows`, Agent archive and deletion commands, Workspace and Chat state, Work cancellation, Ingress, schedules, Runs, JidokaOps exposure, UI controls, audit, and archive tests.
- **Implementation direction:** Apply the OQ2 answer as typed `Jidoka.AgentWorkflows` transitions. Reject new Work before runtime stop. Set Workspaces and Chats to their retained state through public APIs. Settle or cancel open Work with explicit reasons. Save each completed step and resume after failure. If restore is selected, require the main Agent, revalidate the current root and parent grants, restore retained Workspace and Chat state, and keep old Work terminal. Remove `delete_durable_state` from normal public and machine surfaces. Keep only any internal host or migration operation that the retention review proves is required. Root archive and root delete remain impossible.
- **Test scenarios:** Root rejection; leaf archive; parent with descendants; active Work; queued Inbox item; schedule; Chat read access; artifact read access; partial workflow restart; repeated archive; restore or terminal behavior from OQ2; restore after grant revocation; no old Work restart; no public delete operation.
- **Verification:** Run Agent archive and deletion, Work, Workspace, Chat, Ingress, schedule, Run, MCP catalog, and UI tests.
- **Completion signal:** An archived Agent cannot accept work, but its authorized retained history and artifacts remain readable.

#### U11 - Add Work details and bounded Debug details

- **Outcome:** Level 2 explains the current work. Level 3 can inspect the complete hidden system without making it the normal UI.
- **Requirements:** R13, R17, R20.
- **Dependencies:** U5, U8, U9.
- **Affected surfaces:** Chat message metadata, Work query projections, approvals, evidence and source views, cost data, hierarchy queries, runtime health, Bus diagnostics, LiveViews, and tests.
- **Implementation direction:** Add a Work details drawer or panel from a Chat message or active response. Show user terms only. Apply the OQ4 answer to participant attribution and delegated replies. Add a separate Debug route or nested panel with bounded queries for hierarchy, Workers, contracts, attempts, Bus delivery, runtime, and recovery. Page or stream large lists. Redact secrets, prompts marked private, credentials, and raw provider payloads. Keep write controls out of Debug unless an existing admin operation has explicit policy. Leave VSM-specific Debug structure to U13 after OQ5 is resolved.
- **Test scenarios:** Work with no delegation; several Workers; blocked approval; failed attempt and retry; missing cost; redacted secret; 100-Agent tree; disconnected runtime; Bus restart; mobile navigation.
- **Verification:** Run Work projection, authorization, redaction, hierarchy pagination, LiveView stream, and accessibility tests. Run the 100-Agent bounded rendering scenario.
- **Completion signal:** A general user sees simple Chat, while an expert can trace one result to its Work Contract, attempts, evidence, and Agent tree.

#### U12 - Converge catalogs and use Browser and Connect

- **Outcome:** Jidoka has one executable capability registry. JidokaOps projects its allowed surfaces. Agent web work uses Jido Browser. MCP and third-party tools use Jido Connect.
- **Requirements:** R10, R14, R15, R19, R22.
- **Dependencies:** U6, U7.
- **Affected surfaces:** Capability Catalog, Library, manifests, profiles, Agent ToolSources, JidokaOps Catalog, MCP, Jido Actions, Connect catalog adapters, Browser profile, grants, confirmation policy, and tests.
- **Implementation direction:** Implement the provider and projection direction from [the catalog plan](./2026-11-14-1622-converge-capability-operation-catalogs-plan.md). Register each executable target once. Keep surface policy in JidokaOps. Use Jido Connect for connector discovery and execution. Use Jido Browser for search and retrieval with source evidence. Apply effective Agent and Work grants before execution. Keep reusable Agent definitions as a typed library view.
- **Test scenarios:** One registration; MCP-only surface; Agent-only surface; denied grant; required confirmation; expired credential lease; Browser source evidence; unavailable connector; exact library version.
- **Verification:** Run capability, JidokaOps catalog, MCP handler, Connect, Browser profile, authorization, and Agent tool tests.
- **Completion signal:** No executable handler or tool has two authoritative registrations.

#### U13 - Add transparent optional VSM Cells

- **Outcome:** A Workspace can save optional Cell intent, attach one Jido VSM Cell, restore it after restart, and show it only in Debug details.
- **Requirements:** R15, R16, R20.
- **Dependencies:** U4, U5, U6, U7, U11, P3, OQ5.
- **Affected surfaces:** `mix.exs`, dependency lock, Agent derivation, Runtime reconciliation, Workspace coordination intent, startup reconciliation, archive, Debug projection, and VSM integration tests.
- **Implementation direction:** Apply OQ5. Under the recommended answer, add the compatible Jido VSM dependency. Create the Cell root through the normal child-Agent command with a trusted module-backed Cell definition, no Workspace, and a narrow grant. Mark its Derived Agent runtime mode as Cell-managed from the trusted definition. Normal Runtime reconciliation must not activate it through the ordinary Agent path. Save zero or one Cell attachment intent per Workspace with owner, Cell Agent ID, policy version, desired state, and last reconciliation result. Reconcile only through new `Jidoka.Runtime` Cell operations, which call `Jido.VSM.Cell.attach/5` and `detach/3`. Route external work through Work Contracts and the default Bus before it enters a Cell. Treat internal role processes according to OQ5. Detach and archive the Cell root under the selected subtree policy. Do not expose a user VSM selector.
- **Test scenarios:** No Cell default; normal child identity and parent; derived Cell-managed mode; no ordinary double activation; attach through Runtime; direct non-Runtime attach rejection by boundary checks; duplicate attach; owner shutdown and controlled reattach; failed attach cleanup; restart restore; owner mismatch; archive detach; recursive Cell; role Debug inspection; role promotion behavior from OQ5; normal UI has no VSM terms.
- **Verification:** Run Jido VSM's package gate, Jidoka dependency compile, Workspace coordination, startup, archive, recovery, and Debug tests.
- **Completion signal:** A Cell can stop and return from saved intent without changing normal Chat behavior.

#### U14 - Implement the main Agent reset contract

- **Outcome:** The main Agent has one explicit, recoverable reset action that follows OQ1 and remains distinct from Desktop factory reset.
- **Requirements:** R2, R18, R20.
- **Dependencies:** U8, U10, U12, OQ1.
- **Affected surfaces:** `Jidoka.AgentWorkflows`, Agent definition restore, checkpoints, root Workspace and Chat, open Work, ToolSources, connections as selected by OQ1, onboarding architecture, host factory reset docs, audit, UI, and reset tests.
- **Implementation direction:** Convert the OQ1 answer into a typed `Jidoka.AgentWorkflows` reset transition with clear stages and retry. Keep ID `jido`. Stop or settle root work before replacing runtime state. Call only public context APIs and save each completed step. Never delete the whole application database from the running web application. Keep factory reset in the host or launcher.
- **Test scenarios:** Reset while idle; active Work; failed checkpoint delete; Chat transition; child hierarchy retention; connection retention; repeated reset; application restart in each stage; root ID preserved.
- **Verification:** Run Agent restore, checkpoint, Chat, Work, onboarding, release, host-boundary, and recovery tests on both targets.
- **Completion signal:** Reset returns the main Agent to the selected default state without becoming a hidden factory reset.

#### U15 - Extract one internal recovery loop after contracts stabilize

- **Outcome:** Sessions, Chat, Runs, and Work use one private recovery-loop engine for claim, dispatch, settle, retry, and shutdown. Each context keeps its own state rules.
- **Requirements:** R20, R22.
- **Dependencies:** U5, U8, U10, U13, U14.
- **Affected surfaces:** Existing recovery coordinators and task supervisors, new Work recovery, `Jidoka.AgentWorkflows` recovery, application supervision, telemetry, tests, and [the recovery-loop plan](./2026-11-14-1619-extract-internal-recovery-loop-plan.md).
- **Implementation direction:** Re-ground the earlier plan against the new Work, Bus, and Agent transition behavior. Extract only the common private loop. Keep context callbacks responsible for queries, leases, settlement, and terminal errors. Keep `Jidoka.AgentWorkflows` as the durable owner of promotion, archive, and reset progress. Use monitors and deterministic synchronization in tests. Do not add a public recovery framework.
- **Test scenarios:** Context isolation; retry backoff; task crash; coordinator restart; shutdown; Work republish; Chat handoff; promotion resume; archive resume; reset resume; no duplicate settlement; malformed callback result.
- **Verification:** Run every context recovery suite, application supervision tests, `mix jido_v3.recovery`, and telemetry checks.
- **Completion signal:** One engine owns loop mechanics, while no context loses its durable settlement rules.

#### U16 - Contract old surfaces, update vocabulary, and prove the refactor

- **Outcome:** Old UI and API paths are removed after migration. Active documentation matches the final system. Both storage targets and the 100-Agent scenario pass.
- **Requirements:** R1-R24.
- **Dependencies:** U1-U15, U17.
- **Affected surfaces:** Agent workbench, prototype Workspace state, direct Session UI, old root delegates, permanent deletion surfaces, duplicate catalog code, routes, navigation, `CONCEPTS.md`, README, architecture and operations docs, AGENTS instructions, migrations, generated snapshots, and all affected tests.
- **Implementation direction:** Remove the prototype Workspace work from [the earlier plan](./2026-11-14-1618-remove-prototype-workspace-surface-plan.md) as part of the Chat shell removal, not as polish on the old workbench. Apply the vocabulary plan with the smaller final word set. Remove old paths only after searches prove no supported caller. Update the current architecture rule that bans a Bus child. Correct documentation after code contracts settle. Do not split large modules only for size.
- **Test scenarios:** No direct Session navigation; no public permanent delete; no visibility flag; no duplicate executable catalog; no corporate terms in Level 1 or Level 2; migration from current fixtures; 100 Agents; restart; Desktop and Server parity.
- **Verification:** Run focused suites, migration drift checks, both target compiles and tests, browser checks, recovery gate, and `mix precommit`.
- **Completion signal:** The Definition of Done is true and repository searches find no supported old path.

#### U17 - Add the andon board

- **Outcome:** The owner sees every open call and stop, every contract waiting in `returned` or `blocked` with its queue age, and can resolve a stop with a `warranted` verdict in one action.
- **Requirements:** R13, R20, R24.
- **Dependencies:** U4, U5.
- **Affected surfaces:** Work and andon event query projections, a new owner-only LiveView route, router, authorization, approvals, redaction, and tests.
- **Implementation direction:** Add bounded Work queries for open andon events grouped by action and reason, and for contracts in `returned` and `blocked` ordered by queue age, with class of service and cost of delay when present. Serve them from one owner-only route outside the Chat shell, so the board depends on neither OQ3 nor OQ4. Record when the owner first opens an item and when they resolve or accept it; these timestamps feed the JWS north-star measure of accepted contracts per attention-hour. Resolving a stop records the resolution and the `warranted` verdict through the public Work API. Page or stream large lists and apply the U11 redaction rules. Do not add Chat participant attribution here; U11 links Work details to the board after OQ4 is answered.
- **Test scenarios:** No open events; a stop waiting on authority; a call that continued; repeated recovery that became a stop; a returned contract waiting for review; queue-age ordering; `warranted` set to yes, no, and unknown; open and act timestamps recorded once; non-owner access denied; redacted secret; 1,000 events render bounded; restart restores open stops.
- **Verification:** Run Work projection, authorization, redaction, LiveView stream, and recovery tests on both storage targets.
- **Completion signal:** The owner can resolve any open stop from the board, and every resolution records a verdict and both attention timestamps.

### Work Graph

Initial frontier:

- U1 capability retention review
- U2 root hierarchy and authority
- P1 and P2 package planning in their owning repositories

**Executable frontier (re-cut 2026-11-20):** U1-U6 and U17 depend on none of OQ1-OQ5 and can start under separate implementation authority. U7 follows when P1 and P2 are met. U8-U16 stay in the plan; each open question is answered when its first blocked unit comes up, not before.

Parallel work after U2:

- U3 begins after U2.
- U4 begins after U3.
- P1, P2, and P3 can proceed outside Jidoka with separate authority.
- U12 can run in parallel with U8 after U6 and U7 are ready.

Primary integration paths:

```text
U2 -> U3 -> U4 -> U5 -> U6 -> U7
U4 + U5 ------------------> U17
U3 + U4 + U5 -------------> U8
U6 + U7 + U8 -------------> U9 -> U11 -> U13 -> U15 -> U16
U9 + OQ2 -----------------> U10 -> U14 -> U15
U6 + U7 ------------------> U12 -> U14
```

Decision-gated paths:

```text
OQ3 -> U8 -> U9
OQ4 -> U8 -> U11
OQ5 -> U13 -> U15
OQ2 -> U10 -> U14
OQ1 -> U14
U13 -----> U15 <----- U14
```

Final integration:

- U16 depends on every implementation unit, including U17. It is the only unit that removes all old contracts and declares repository-wide completion.

### Verification Contract

All commands run from `/Users/mhostetler/Source/Jido/jidoka` unless a gate names another repository.

| Gate | Applies to | Evidence | Done signal |
| --- | --- | --- | --- |
| Agent hierarchy contracts | U2, U6, U9, U10, U14 | Focused Agent, replay, Store, deletion, and onboarding tests | Root, parent, cycle, grant, and archive rules pass |
| Workspace durability | U3, U8-U10, U14 | Workspace, storage, backup, and target lifecycle tests | Files and ownership survive restart on both targets |
| Work and Bus recovery | U4-U6, U8, U11, U15, U17 | Work state tests, Agent Operation tests, Bus restart tests, recovery gate | Saved work resumes with no duplicate contract |
| Chat product flow | U8-U11, U14 | Chat, Session handoff, onboarding, router, and LiveView tests | Level 1 work completes only through Chat |
| Package use | U7, U12, U13 | Jido Core CI, skill package validator, Connect, Browser, and VSM package gates | Jidoka consumes full supported package contracts |
| Authorization and privacy | U2, U4, U6, U11-U13, U17 | Grant subset, credential lease, redaction, traversal, and denial tests | No child or UI obtains wider access |
| Capacity and UX | U11, U16 | 100-Agent hierarchy scenario and browser inspection | Primary UI stays bounded; Debug remains usable |
| Recovery | U5, U8, U13-U15 | `mix jido_v3.recovery` for Desktop and Server | Required restart scenarios pass |
| Repository | U16 | Both target compile and test gates plus `mix precommit` | No relevant warning, test failure, or format drift |

Supported final commands:

```sh
mix test
MIX_TARGET=desktop mix compile --force --warnings-as-errors
MIX_TARGET=desktop mix test
MIX_TARGET=server mix compile --force --warnings-as-errors
MIX_TARGET=server mix test
mix jido_v3.recovery
MIX_TARGET=server mix jido_v3.recovery
mix precommit
```

Migration drift commands must use the final Domain list after `Jidoka.Work` and durable Workspace resources exist. The implementer must confirm the exact Ash commands with `mix help` before the first migration unit. Generate migrations with the repository-required `mix ecto.gen.migration` path and keep PostgreSQL and SQLite snapshots aligned.

Requirement traceability:

| Requirement | Units | Primary evidence |
| --- | --- | --- |
| R1 | U8, U16 | Chat and router flow tests |
| R2 | U2, U10, U14 | Root guard and reset recovery tests |
| R3 | U2, U6 | Tree and authority property scenarios |
| R4 | U3, U8, U9 | Joined visibility and LiveView tests |
| R5 | U3 | Desktop and Server Workspace restart tests |
| R6 | U3, U6 | Prefix and nearest-ancestor access tests |
| R7 | U4-U6 | Work state, idempotency, and direct-work default contract tests |
| R8 | U4, U11 | Contract-to-attempt history and candidate-set tests |
| R9 | U5 | Bus ordering, restart, and recovery tests |
| R10 | U6, U12 | Definition and child creation tests |
| R11 | U9 | Identity-preserving promotion tests |
| R12 | U10 | Archive retention and surface-removal tests |
| R13 | U8, U11, U13, U17 | Level 1-3 navigation and bounded query tests |
| R14 | U7 | Complete skill resource tests |
| R15 | U5, U7, U12, U13 | Package contract tests |
| R16 | U13 | Cell intent and restart tests |
| R17 | U8, U11, U16 | Copy and forbidden-term review |
| R18 | U3, U8, U14 | Onboarding and reset tests |
| R19 | U4-U6, U8 | Cross-Workspace Work flow test |
| R20 | U2-U5, U11, U13-U17 | Recovery, dual-target, and 100-Agent tests |
| R21 | U7, U16 | Dependency and documentation review |
| R22 | U1, U12, U15, U16 | Retention matrix, catalog, recovery, and cleanup gates |
| R23 | U4, U6 | Limits-profile defaulting and `external-write` profile tests |
| R24 | U4, U17 | Andon board projection, resolution, and attention-timestamp tests |

### Rollout and Recovery

Use expand, migrate, and contract.

1. **Expand:** Add hierarchy, Workspace, Work, and Bus data without removing current UI paths. Add dual-target migrations and snapshots.
2. **Migrate domain callers:** Route child creation, delegation, and cross-Workspace work through the new contracts.
3. **Migrate product UI:** Add the Chat Workspace shell and onboarding handoff. Keep the old Agent workbench available only until the new flow passes.
4. **Migrate advanced behavior:** Add promotion, archive, Debug, package integrations, and optional VSM.
5. **Contract:** Remove direct Session UI, prototype Workspace state, duplicate catalog registration, permanent delete surfaces, and stale words.
6. **Recover:** Work Contracts remain the source for restart. Workspace file storage remains durable. Bus notices can be republished. VSM runtime can be reattached from intent.

Before each schema contract step, back up Desktop data and use the normal Server database backup process. Do not cross a destructive data migration point until both target migration tests pass. After the contract phase, rollback to code that does not understand the new hierarchy and Workspace schema is unsafe. Use forward recovery instead.

### Risks and Assumptions

- **Risk:** The worktree already has unrelated modified and untracked files. **Control:** Make each unit inspect status and avoid overwriting current Agent Operation, Session recovery, onboarding, design spike, and plan work.
- **Risk:** Root and subtree changes can orphan authority or work. **Control:** Use one durable command, cycle checks, grant subset checks, and resumable archive and promotion workflows.
- **Risk:** Bus delivery is at least once and memory-backed. **Control:** Save before publish, make consumers idempotent, acknowledge after durable settlement, and recover from Work Contracts.
- **Risk:** Workspace files are outside the database transaction. **Control:** Save provisioning state and make create, archive, promotion, and reset workflows resumable.
- **Risk:** The complete Jido skill cannot run through the current Core loader. **Control:** Treat P1 as a package prerequisite. Do not flatten or fork the skill inside Jidoka.
- **Risk:** Optional VSM can create many hidden Agents. **Control:** Keep it off by default, save desired intent, use bounded Debug queries, and apply the same Work and authority rules.
- **Risk:** A large UI rewrite can preserve old domain mistakes. **Control:** Finish hierarchy, Workspace, Work, and Bus contracts before the Chat shell.
- **Assumption:** The authenticated product remains single-owner during this refactor. A multi-user authority model needs a new Product Contract.
- **Assumption:** Existing active non-root Agents can become direct children of `jido` during migration. U2 must stop if current data has an explicit ownership rule that contradicts this.
- **Assumption:** Additional user-created Buses are a later advanced phase. This refactor preserves Jido's ability to start them, but it adds no product API or UI for them. A later request needs its own ownership, policy, lifecycle, and Debug plan.

### Open Planning Decisions

| Decision | Status | Owner | Blocks | Next action |
| --- | --- | --- | --- | --- |
| OQ1 main Agent reset retention | Blocking | Product owner | U14 and reset verification | Accept or change the recommended retention set |
| OQ2 archive subtree and restore behavior | Blocking | Product owner | U10, U14, U15, U16 | Choose subtree action and reversible or terminal archive |
| OQ3 Chat cardinality per Workspace | Blocking | Product owner | U8, U9, U11, U14, U16 | Choose one home Chat only or home plus peer Chats |
| OQ4 multi-Agent participation in one Chat | Blocking | Product owner | U8, U11, Chat recovery, U16 | Choose real Agent bindings or attributed delegated results |
| OQ5 VSM role identity | Blocking | Product owner | U13, U15, U16 | Choose durable product Agents or derived Cell runtime roles |

### Definition of Done

- OQ1-OQ5 have explicit owner answers and the plan is updated to `implementation-ready` before their blocked units start. U1-U6 and U17 do not wait for them.
- U1-U17 are complete in dependency order.
- Root, hierarchy, authority, Workspace, Work, Bus, Chat, promotion, archive, and reset invariants pass on PostgreSQL and SQLite.
- The full Jido skill package is consumed through a safe Jido Core contract.
- Browser work uses Jido Browser. MCP and third-party work use Jido Connect. Optional Cells use Jido VSM.
- The primary UI shows only Chat and Workspace concepts plus Agent selection.
- Level 2 and Level 3 provide the required evidence and inspection without exposing secrets.
- A 100-Agent scenario does not create duplicate identity, lose parent links, or render an unbounded primary list.
- Direct Session conversation UI, prototype Workspace state, normal permanent deletion, duplicate executable catalog registration, and stale public vocabulary are gone.
- Active README, concepts, architecture, onboarding, storage, recovery, and operations documents match the implementation.
- `mix jido_v3.recovery`, both storage-target gates, browser checks, and `mix precommit` pass.
- No unresolved blocker is hidden as an assumption.

### Planning Sources

- Current Agent, Chat, Session, Workspace, catalog, application, router, onboarding, storage, and test code in this repository
- [`2026-11-14-1618-remove-prototype-workspace-surface-plan.md`](./2026-11-14-1618-remove-prototype-workspace-surface-plan.md)
- [`2026-11-14-1619-extract-internal-recovery-loop-plan.md`](./2026-11-14-1619-extract-internal-recovery-loop-plan.md)
- [`2026-11-14-1620-durable-agent-work-contract-plan.md`](./2026-11-14-1620-durable-agent-work-contract-plan.md), superseded for Work Contract semantics by R7, R8, KTD4, and KTD5
- [`2026-11-14-1621-chat-first-product-surface-plan.md`](./2026-11-14-1621-chat-first-product-surface-plan.md), superseded for Workspace ownership and Chat behavior by R1, R4, KTD7, OQ3, and OQ4
- [`2026-11-14-1622-converge-capability-operation-catalogs-plan.md`](./2026-11-14-1622-converge-capability-operation-catalogs-plan.md), incorporated into U12
- [`2026-11-14-1623-simplify-public-vocabulary-plan.md`](./2026-11-14-1623-simplify-public-vocabulary-plan.md), narrowed by R17
- [`2026-11-14-1624-correct-documentation-drift-plan.md`](./2026-11-14-1624-correct-documentation-drift-plan.md), incorporated into U16
- [`2026-11-14-1625-capability-retention-review-plan.md`](./2026-11-14-1625-capability-retention-review-plan.md), incorporated into U1
- Local Jido Core Signal Bus and skill-loader source
- Local Jido Workspace and Jido VSM package documentation and source
- The `agentjido/skills` package layout and Jido method references
- The product comparison sources for Paperclip and Grok Bot, used only to frame the requested product direction
- [JWS Work Contract v1 choices](../../../../JidokaWorkSystem/docs/decisions/2026-11-20-work-contract-v1-choices.md) (WC1–WC9, accepted 2026-11-20)
- [JWS Work Contract specification](../../../../JidokaWorkSystem/docs/plans/2026-11-20-work-contract.md) (draft 4)
- [JWS working positions](../../../../JidokaWorkSystem/docs/decisions/2026-11-20-working-positions.md) (P0–P6, accepted 2026-11-20)
- [JWS product strategy choices](../../../../JidokaWorkSystem/docs/decisions/2026-11-20-product-strategy-choices.md) (S1–S6, accepted 2026-11-20)

## Adapter Results

- Markdown: canonical at `docs/plans/2026-11-14-2043-chat-first-agent-organization-refactor-plan.md`
- HTML: not requested
- Beadwork: not requested
