---
name: phoenix-ash-context-review
description: Review one Ash domain or Phoenix backend context. Map its public API, resources and actions, authorization, data integrity, OTP ownership, Phoenix adapters, and contract-focused tests. Use for a focused Ash and Phoenix subsystem review, not a full application or frontend review. Report by default; change code only when requested.
---

# Phoenix Ash Context Review

Review one Ash domain, Phoenix context, or cohesive backend namespace as a
product boundary. Find unclear ownership, weak Ash contracts, leaked persistence
details, invalid state paths, unnecessary OTP processes, and test gaps at public
and durable boundaries.

Report findings by default. Do not change production code, migrations, or tests
unless the user explicitly asks for changes.

## Scope

The normal scope is one named Ash domain, Phoenix context, or backend namespace,
for example `MyApp.Billing`. Include only the code needed to trace that scope:

- Its public context module, Domain code interface, resource code interfaces,
  and modules under its namespace.
- Its Ash Domain, resources, actions, changes, validations, policies, and data
  layer configuration.
- Its migrations and snapshots when they define context invariants.
- Phoenix controllers, plugs, channels, LiveViews, JSON:API or GraphQL surfaces,
  and jobs that call the reviewed code.
- OTP children that own the context's lifecycle or concurrency.
- Focused tests and shared contract tests that cover the context.
- Direct callers needed to establish the real public contract.

Do not expand into a full application review. Treat sibling domains, contexts,
and namespaces as callers or dependencies unless the user includes them. Do not
review templates, CSS, or client-side behavior except where they establish a
backend contract.

If the context is not clear from the request or conversation, ask for its module
or path before detailed inspection.

## Review rules

- Use repository instructions and installed dependency versions as the source of
  truth.
- Check the working tree and reviewed revision. Preserve unrelated changes.
- Review the current code, including relevant untracked files. Do not infer the
  design only from commit messages or a prior report.
- Existing threads and reviews are leads. Verify their claims against current
  code.
- A long module, an Ash resource, a thin facade, or a low coverage number is not
  a finding by itself.
- Keep a framework-required concrete module public only when the requirement is
  real and documented. Framework access does not justify broad mutation access.
- Prefer the database for durable uniqueness and integrity. Do not propose a
  GenServer lock for a database invariant.
- Do not add an OTP process only to organize functions. Add one only for real
  lifecycle, concurrency, isolation, or resource ownership.
- Do not recommend generic CRUD, a new Store layer, or more modules as a default.
  Each layer must hide policy, protect an invariant, or isolate an effect.
- Separate expected domain and Ash errors from unexpected process faults. Broad
  rescue clauses that hide defects require concrete evidence before they become
  a finding.
- Distinguish a missing test from a demonstrated defect.

## Preparation

1. Read applicable `AGENTS.md` and subtree instructions.
2. Run `git status --short --branch` in the selected repository.
3. Record the reviewed commit, local changes, review target, and included paths.
4. Inspect `mix.exs`, `mix.lock`, config, aliases, and test support to identify the
   installed Phoenix, Ash, data-layer, authentication, and policy packages.
5. Read the installed package documentation for any version-sensitive feature
   before making a framework claim. Prefer local dependency documentation, then
   official package documentation.
6. Discover the repository's format, compile, test, coverage, migration drift,
   and static-analysis commands. Do not assume their names.
7. Read [Ash context review lenses](references/ash-context-lenses.md) before
   assessing the implementation.

## Review workflow

### 1. Build the context inventory

List production modules and focused tests. Use one row per module or small module
group. Record:

- File and role.
- Public, framework-required, or internal status.
- Data and behavior owned.
- Direct context dependencies.
- Phoenix or OTP role.
- Focused test evidence.
- Initial boundary assessment.

Identify the public context module or code interface, Domain, resources,
persistence helpers, value types, adapters, workers, and web entry points.
Verify roles from code and callers.

### 2. Establish the context contract

State what the context owns and what it does not own. Trace each public operation
from its caller through the context to its effect and result.

For each important operation, record:

- Input and actor or scope.
- Named Ash action or plain Elixir operation used.
- Validation and authorization owner.
- Database, external, or process effects.
- Transaction boundary.
- Public result and error vocabulary.
- Recovery, retry, or cleanup behavior where applicable.

Trace at least one success path and one reachable failure path. For stateful
operations, also trace one forbidden, duplicate, or stale transition.

### 3. Review the public and Phoenix boundaries

Check whether callers can use one coherent application API, Domain code
interface, or context API without knowing Ash resource fields, data-layer
modules, query construction, transition order, or internal adapters.

Inspect whether:

- Controllers, LiveViews, plugs, channels, and jobs call a deliberate public API.
- Web modules repeat validation, authorization, state transitions, or persistence
  rules that belong to the context.
- All entry points enforce the same access rule, including API and background
  paths.
- A Phoenix process performs long or blocking work without a suitable boundary.
- Public maps and structs have stable, documented meanings.
- Application or namespace exports expose mutable resources, persistence helpers,
  Domains, adapters, or codecs without a verified framework need. When the
  project uses an explicit boundary library, include its export rules.

Classify the context interface as deep, adequate, shallow, or leaky. Explain the
caller knowledge that supports the classification.

### 4. Review Ash design and persistence

Apply every relevant section of the Ash lens reference. Give special attention
to these questions:

- Are actions named for business intent, with accepted inputs kept narrow?
- Do actions own their changes, validations, preparations, authorization, and
  transaction intent, or does a Store/caller assemble those rules each time?
- Can direct resource access bypass a context invariant or event ledger?
- Do identities, constraints, foreign keys, check constraints, and indexes enforce
  durable invariants under concurrency?
- Are reads and writes actor-aware where authorization is required?
- Are `authorize?: false` and internal actions narrow, justified, and contained?
- Can a general update action produce an invalid state transition?
- Do upserts, atomic updates, locking, or optimistic locking match the actual
  concurrent-write contract?
- Are relationships, loads, calculations, and aggregates used without leaking
  hidden query cost or authorization gaps?
- Are hooks and external effects placed on the correct side of the transaction?
- Do migrations and resource snapshots match the resource contract for each
  supported data layer?

Do not require all business logic to live inside Ash. Plain functions are valid
for pure calculations, canonicalization, codecs, and state transitions. The
finding is duplicated or bypassable policy, not the mere presence of a facade or
helper module.

### 5. Review data and OTP ownership

Classify important data as durable, derived, transport, process-local, or public
view data. Find copied facts and competing state machines.

For every process, task, timer, registry entry, lease, or worker, record:

- State and lifecycle owned.
- Supervisor and restart behavior.
- Blocking work and concurrency limit.
- Cleanup after success, failure, timeout, or owner death.
- Durable recovery source.
- Relationship to Ash transactions and external effects.

Prefer pure transitions before process coordination. Check that a GenServer does
not perform an unbounded batch or slow external call in its callback. Check retry
delay, maximum attempts, terminal failure, idempotency, and observability where
work can repeat.

### 6. Assess tests and coverage

Run focused tests when safe. Generate coverage only through repository-supported
commands and state whether the data is fresh.

Map tests to contracts, not files. Assess:

- Public application API success, validation, and normalized errors.
- Named Ash actions, policies, and direct resource bypass attempts.
- Database constraints and concurrent writes.
- Transactions, rollback, hooks, and external-effect ordering.
- Valid, forbidden, duplicate, and stale state transitions.
- Phoenix authentication and authorization across every route type.
- OTP restart, cleanup, backpressure, retry, and lease behavior.
- PostgreSQL, SQLite, or other supported adapter differences.
- Real integration wiring versus mocked success paths.

Treat generated Ash DSL line coverage as weak evidence. Report coverage first for
the public API, custom changes and validations, transition code, adapters,
workers, and error paths. Use message barriers, monitors, or controlled adapters
for concurrent tests. Do not accept sleeps as proof.

### 7. Verify and rank findings

For each candidate finding:

1. Re-read the exact code and direct callers.
2. State the required contract or invariant.
3. Identify a reachable trigger or concrete maintenance cost.
4. Run the smallest safe probe that resolves uncertainty, when useful.
5. Search the context for the same root cause.
6. Compare the smallest viable fix with any proposed new abstraction.

Use these classes:

- **Defect**: A reachable contract or integrity violation.
- **Safe refinement**: A concrete reduction in leakage, duplication, or change
  scope without a behavior change.
- **Design decision**: A choice that changes ownership, API, or guarantees.
- **Investigation**: A specific unresolved question and a way to answer it.

Use priorities:

- **Critical**: Security, privacy, or durable data corruption.
- **High**: Bypassable core invariant, broken authorization, unsafe concurrency,
  or unrecoverable lifecycle failure.
- **Medium**: Leaky boundary, duplicated policy, inconsistent contract, or major
  untested failure path.
- **Low**: Local clarity, naming, or placement issue with limited effect.

Do not force a minimum finding count. A clean context is a valid result.

## Required report

Lead with the assessment. Then provide:

1. **Scope and source state**: target, revision, local changes, included web and
   persistence paths, and review limits.
2. **Module table**: module, file, purpose, ownership, boundary status, and focused
   test status.
3. **Boundary contract**: owned concepts, public operations, direct dependencies,
   and one compact call or dependency flow when useful.
4. **Strong design choices**: rules and boundaries to preserve.
5. **Findings**: ordered by priority. Give each an ID, class, confidence,
   `file:line`, fact, violated contract or cost, smallest recommendation,
   compatibility effect, and verification test.
6. **Ash assessment**: actions, authorization, invariants, transactions,
   relationships, data layers, and framework exposure.
7. **OTP assessment**: process ownership, blocking work, failure, recovery, and
   supervision. State when no process is needed.
8. **Test assessment**: commands and results, useful current tests, meaningful
   coverage, and missing contract tests.
9. **Target shape and change order**: only when changes are justified. Keep the
   current public API stable where possible. Give small stages and a safe stop
   point.

Use a table when it makes repeated module or contract comparisons easier. Do not
write a report file unless the user asks.

## Apply mode

When the user explicitly asks to fix findings:

- Apply only verified defects and authorized refinements in the named review
  scope.
- Preserve unrelated worktree changes and public contracts unless the user
  authorizes a break.
- Put durable rules in named Ash actions and database constraints where they
  belong. Do not hide a context rule in a controller or one Store caller.
- Keep framework-required resources narrowly exposed. Remove unused generic
  actions when they permit bypass of the intended workflow.
- Add focused regression and contract tests before or with the change.
- Run format, warnings-as-errors compilation, focused tests, migration or snapshot
  drift checks, and broader tests proportional to the changed boundary.
- Report changed files, verification results, unresolved findings, and limits.
- Do not commit, push, or open a pull request unless requested.

## Completion check

Before delivery, confirm that the review:

- Covered every module and responsibility in the named review scope.
- Traced public success, failure, and forbidden paths.
- Distinguished Ash framework requirements from accidental exposure.
- Checked policies, database invariants, concurrency, and transaction placement.
- Checked Phoenix entry points and OTP lifecycle ownership when present.
- Assessed tests by contract and ignored generated coverage noise.
- Used current code evidence and exact line references.
- Proposed no new process, wrapper, Store, or module without a concrete benefit.

