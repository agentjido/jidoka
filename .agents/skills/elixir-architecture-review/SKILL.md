---
name: elixir-architecture-review
description: Review an Elixir or OTP codebase through its module namespace tree. Assess module responsibility, functional data boundaries, OTP lifecycle ownership, layer dependencies, interface depth, and test coverage. Use when the user explicitly requests this skill or asks for an Elixir architecture review with this method.
---

# Elixir Architecture Review

Review an Elixir or OTP codebase through its module namespace tree. Find ways
to reduce concepts, make ownership clear, deepen interfaces, and let one
namespace segment change without unrelated edits.

Report findings by default. Do not change production code unless the user
explicitly requests a change.

## Inputs

Use these inputs when the user provides them:

- Review scope: package, application, directory, subsystem, or namespace.
- Review depth: survey, focused review, or full review.
- Public contracts that must remain stable.
- Architectural constraints.
- Test and coverage commands.
- Reference implementations.
- Read-only paths.

If an input is absent, use repository instructions and current code as the
source of truth. State each important assumption.

## Required preparation

1. Locate and read the repository instruction files that apply to the review
   scope, such as `AGENTS.md`.
2. Read more specific instruction files for each reviewed subtree.
3. Check the worktree status. Preserve unrelated local changes.
4. Identify read-only or reference directories before inspection.
5. Define the review boundary before detailed inspection.
6. Inspect project configuration to find test, coverage, quality, and static
   analysis commands. Do not assume command names.

## Non-goals

- Do not judge architecture from file length alone.
- Do not recommend one module for each function or callback.
- Do not add a process only to organize code.
- Do not add a behavior, protocol, or adapter without a real substitution
  boundary.
- Do not make internal modules public to simplify tests.
- Do not use total coverage as proof of good design.
- Do not force a standard namespace tree onto the project.
- Do not copy concepts from a reference implementation without a clear need.

## Review sequence

Perform the review in this order. Later findings must use evidence from the
earlier phases.

### Phase 1: Build the namespace inventory

Inventory production modules and tests. Group modules by namespace path and
architectural role.

For each important module or namespace group, record:

- Purpose.
- Public or internal status.
- Data owned.
- Behavior owned.
- Direct dependencies.
- Main callers.
- Process role, if any.
- Focused tests.

Verify each role from code. A module name or module document is not sufficient
evidence.

Look for:

- Two modules with the same role.
- One module with unrelated reasons to change.
- A namespace whose children do not share one concept.
- A public name that exposes an internal implementation detail.
- Pass-through modules that do not hide policy or complexity.
- Large modules with small and coherent interfaces. Do not split these without
  another reason.

### Phase 2: Derive the actual layers

Derive layers from dependency direction. Do not assume that directories show
the real architecture.

Possible layers can include:

- Public contracts and domain vocabulary.
- Canonical domain data.
- Authoring or input syntax.
- Validation and normalization.
- Encoding and decoding.
- Compilation or planning.
- Durable runtime data and pure transitions.
- OTP coordination.
- Dispatch, persistence, and external adapters.
- Inspection, logging, and telemetry.

Include only layers that the code supports.

For each dependency across layers, classify it as:

- Intended dependency.
- Convenience dependency.
- Inverted dependency.
- Cycle.
- Shared knowledge with no clear owner.

Give special attention to dependencies from data modules to processes,
storage, timers, telemetry, codecs, or public facades.

### Phase 3: Review the functional data foundation

Identify important structs, types, tagged tuples, maps, exceptions, behaviors,
and protocols.

Classify data as:

- Canonical domain data.
- Immutable derived data.
- Durable runtime data.
- Transient planning data.
- Process-local runtime data.
- External transport or storage data.

For each important data structure, ask:

- Who constructs it?
- Who validates it?
- Who can change it?
- Is its invariant explicit?
- Does its type show valid states?
- Does it contain local process values or runtime capabilities?
- Is the same fact stored in more than one place?
- Does conversion happen at one boundary or across the system?

Use this design order:

1. Define functional data.
2. Define pure operations and state transitions.
3. Add OTP processes to own lifecycle, concurrency, and failure.

This order follows the data-first approach in *Designing Elixir Systems with
OTP*.

Flag process code that owns a business rule which can be a pure transition.
Flag data code that calls a process or runtime service.

### Phase 4: Review OTP ownership

Inventory each supervisor, `GenServer`, Registry, Task, worker, timer owner,
dispatcher, and storage adapter.

For each process, record:

- State owned.
- Lifecycle owned.
- Failure boundary.
- Supervisor and restart policy.
- Callers and messages.
- Cleanup behavior.
- Recovery behavior.
- Backpressure or concurrency limit.

Check:

- One process owns one clear lifecycle.
- Callback functions coordinate work instead of defining domain rules.
- Message order does not change semantic results.
- Process identity is not durable domain identity.
- Timers, PIDs, ports, and references remain process-local.
- Crashes do not leave tasks, timers, leases, or registrations behind.
- Alternate execution modes use the same semantic core.
- Storage transitions are atomic at the declared contract boundary.
- Supervision strategy matches the dependency and failure model.

### Phase 5: Review interface depth

Apply Ousterhout's modular design principles. Prefer deep modules: small
interfaces that hide substantial policy and implementation detail.

Reference:
https://web.stanford.edu/~ouster/cgi-bin/cs190-winter18/lecture.php?topic=modularDesign

For each important interface, inspect:

- Number of concepts a caller must understand.
- Number of ordered calls required for one operation.
- Internal types exposed to callers.
- Options forwarded through several layers.
- Errors that belong to another layer.
- Pass-through functions with no policy.
- Callbacks that expose implementation phases.
- Knowledge duplicated across callers.

Classify an interface as:

- Deep: small contract and substantial hidden policy.
- Adequate: clear contract and limited leakage.
- Shallow: interface complexity is close to implementation complexity.
- Leaky: callers must understand internal state or call order.

Do not recommend a new abstraction unless it hides duplicated knowledge,
unstable policy, or a real external boundary.

### Phase 6: Review tests and coverage

Map tests to contracts and invariants, not only to source files.

Distinguish:

- Direct unit coverage.
- Shared adapter contract coverage.
- Process lifecycle coverage.
- Integration coverage.
- Example or documentation coverage.
- Indirect line coverage with no focused assertion.

Prioritize tests for:

- Canonical data validation.
- Pure state transitions.
- Deterministic ordering and failure selection.
- Adapter contracts.
- Persistence and recovery boundaries.
- Duplicate or stale messages.
- Process cleanup and supervision.
- Public error normalization.

When coverage data exists, report weak architectural boundaries before weak
generated code. If coverage data is stale, say so. If a coverage command is
run, report both test results and coverage-threshold results.

Follow repository test rules. Do not use sleeps or elapsed time as proof.

## Evidence standard

Each important finding must include:

- An observed fact.
- The affected contract or invariant.
- At least one file and line reference.
- The change pressure or failure mode.
- A specific recommendation.
- The expected reduction in concepts, dependencies, or edit scope.

Separate facts from recommendations. Mark each inference as an inference.

Do not report a concern only because a module is long, short, private, or
poorly covered. Connect the concern to ownership, coupling, invalid states,
failure behavior, or change cost.

## Finding priority

Use these priorities:

- **Critical**: Can corrupt durable state, violate core semantics, leak local
  runtime values into stored data, or break recovery.
- **High**: Creates an inverted dependency, duplicates a core rule, or makes a
  common change cross several layers.
- **Medium**: Weakens information hiding, creates a shallow interface, or
  leaves an important invariant without focused tests.
- **Low**: Naming, placement, or local simplification with limited change risk.

Order findings by architectural effect, not by file order.

## Recommendation types

Use an explicit action for each recommendation:

- **Cut**: Remove behavior or an abstraction that adds no distinct value.
- **Combine**: Put concepts with one invariant and one change reason together.
- **Move**: Put behavior in the layer that owns the relevant data or policy.
- **Rename**: Make the architectural role clear without changing behavior.
- **Isolate**: Put a compatibility or side-effect boundary around stable core
  logic.
- **Deepen**: Replace several exposed steps with one coherent operation.
- **Test**: Add focused proof for a contract or invariant before refactoring.

For each proposed move, identify the old owner and the new owner.

## Required report

Lead with the result. Keep the report proportional to the requested depth.

### 1. Executive assessment

- Current architectural center.
- Strongest existing boundary.
- Main source of complexity.
- Most important recommended direction.

### 2. Module-tree map

For each namespace group, show:

- Role.
- Data and behavior ownership.
- Main dependencies.
- Public surface.
- Focused test status.
- Boundary concerns.

### 3. Layer model

- Actual layers.
- Intended dependency direction.
- Incorrect or unstable dependencies.
- Shared knowledge with no clear owner.

Use a compact dependency diagram when it makes direction clearer.

### 4. Prioritized findings

For each finding, include:

- Priority and short title.
- Evidence.
- Architectural cost.
- Specific action.
- Target owner and interface.
- Tests required before the change.

### 5. Data and process model

- Durable data.
- Transient data.
- Process-local data.
- Pure transitions.
- Side effects and their owners.
- Incorrect crossings.

### 6. Test assessment

- Commands and results, if commands were run.
- Boundary coverage gaps.
- Contract and invariant tests to add.
- Generated-code gaps that can be ignored or configured separately.

### 7. Target architecture

- Proposed namespace tree.
- Stable public contracts.
- Deep internal interfaces.
- Modules to cut, combine, move, rename, or isolate.

Do not present the target tree as a goal by itself. Explain how it reduces
dependency direction, concept count, and edit scope.

### 8. Change sequence

Provide small stages. Each stage must include:

- Boundary or invariant protected.
- Tests added first.
- Code move or reduction.
- Compatibility effect.
- Verification command.
- Safe stop point.

## Example architecture change map

This fictional example shows the required evidence chain. Keep a real report
specific to the reviewed code.

### Verdict

The architectural center is the relationship between immutable compiled data,
durable Run data, pure transitions, and one OTP coordinator. The strongest
boundary is the separation of compiled data from Run state. The main problem
is that planning code also performs dispatch and telemetry effects.

### Keep, change, and defer

**Keep**

- Compiled program data is immutable.
- Run transitions return new data.
- PIDs, timers, and adapters remain in process-local state.

**Change**

- Planning calls Dispatcher and Telemetry directly.
- A durable Run module calls a runtime Wait module.
- DSL compilation generates a dependency on the execution facade.

**Defer**

- Do not split large extension modules until caller or co-change evidence
  shows that they have unrelated owners.

### Example finding

**High confidence — Isolate execution planning**

- **Fact:** `Engine.run/4` selects work, starts telemetry, and dispatches calls.
  `Server` repeats part of the work-selection path. Evidence:
  `lib/example/engine.ex:28` and `lib/example/server.ex:117`.
- **Invariant:** Immediate and managed execution must use the same semantics.
- **Cost:** A work-selection change requires edits in two execution paths.
- **Action:** Move decisions to `Planner.plan/3`. Return data commands such as
  `{:dispatch, run, deliveries}` or `{:complete, run, result}`. Keep dispatch,
  telemetry, and timers in the runtime shell.
- **Trade-off:** Commands become a new internal contract and must remain small.
- **Tests:** Given the same compiled data and Run, both execution modes must
  receive the same command and produce the same result.

### Boundary change

```text
Current:
Engine ──→ planning + Dispatcher + Telemetry
Server ──→ planning + Dispatcher + persistence

Target:
                   ┌─→ Immediate ─→ Dispatcher and Telemetry
Run + Compiled ─→ Planner
                   └─→ Server ────→ Dispatcher and persistence
```

### Incremental sequence

1. Add equivalence tests for immediate and managed execution.
2. Extract pure work selection into `Planner` without changing public APIs.
3. Make both execution paths consume Planner commands.
4. Remove duplicated decision code.
5. Stop when both paths use one semantic owner and all focused tests pass.

This is evidence based because it connects an observed dependency to an
invariant, a change cost, a named owner, a trade-off, and tests.

## Completion check

Before delivery, confirm that the report:

- Covers the requested scope.
- Uses current code evidence.
- Separates facts from recommendations.
- Includes test coverage at architectural boundaries.
- Gives concrete code cuts or boundary moves.
- Does not prescribe extra abstraction without evidence.
- Provides an incremental sequence with safe stop points.
