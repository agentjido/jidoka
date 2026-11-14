# Concepts

Shared domain vocabulary for this project — entities, named processes, and
status concepts with project-specific meaning. Seeded with core domain
vocabulary, then accretes as ce-compound and ce-compound-refresh process
learnings; direct edits are fine. Glossary only, not a spec or catch-all.

## Agent Identity

### Agent Definition

A reusable JSON or Catalog definition. It has behavior and defaults. It is not
a running process and it is not a durable Agent.

### Capability Manifest

Typed operator metadata for one trusted Catalog key and version. It includes a
label, schemas, current dependency readiness, and safe unavailable reasons.
The manifest describes trusted code. It does not authorize an Agent to use the
capability.

### Bot Builder

A transport-neutral command that validates operator fields and exact Catalog
selections, creates a normal Agent document, and saves the Agent with explicit
activation and desired availability. The builder does not create a second Bot
entity.

### Agent

One durable and independent use of an Agent Definition. It has one permanent
ID, its own copied definition, state, checkpoint, Scheduler plugin state, and
Inbox. It does not keep an ownership link to the source definition.

Two Agents made from the same Agent Definition have different IDs and
do not share state or work. The `jidoka.agent` document describes one Agent. It
is not an Agent Definition record.

### Agent Deletion Tombstone

A durable product record that saves permanent deletion progress. Its completed
state reserves the deleted external Agent identity and prevents silent reuse.

### Live Agent Process

The current local Jido process for one Agent. Jidoka uses the stable
`Jido.Agent.Address` made from the Jido namespace and Agent ID. The process
can stop, hibernate, and start again. The Agent ID does not change.

## Agent Domain

### Stored View

The durable Agent authority, including its canonical document, definition
history position, event-stream position, readiness, and desired availability.

### Derived View

A rebuildable value made from the Stored View for validation and runtime use;
it is not a second durable authority.

### Runtime View

A current observation of the Agent in Jido, including whether it is absent,
dormant, hibernated, running, or unavailable.

### Stream Version

The ordered position of an Agent event and the concurrency token for durable
Agent commands.

Every accepted Agent event advances this value, including events that do not
change the canonical definition.

### Definition Version

The ordered position of a canonical Agent document in its append-only
definition history.

Only a new accepted definition advances this value. A restore copies a
historical definition into a new head instead of moving the value backward.

### Definition Status

The readiness of the current Agent definition for runtime availability.

A definition remains unavailable while its reset preparation is incomplete.

### State Policy

The rule that says whether a definition change keeps compatible saved runtime
state or replaces it with the new definition's initial state.

### Agent Operation

One durable, idempotent submission to one Agent. Jidoka stores the operation
before Jido accepts work. The Agent Operation ID is also the Jido Turn ID.
Jido retains the exact terminal Turn result until Jidoka acknowledges it.

An Agent Operation is product work state. It is not a Jidoka Operation from
the machine-operation catalog.

## Runtime Lifecycle

### Hibernate

A runtime-only transition that checkpoints and stops an Agent in the pool
without changing durable Agent intent or Agent versions.

### Thaw

A runtime-only transition that restores a hibernated Agent in the pool and
waits for it to become ready without changing durable Agent intent or Agent
versions.

## AI Session History

### Session

A durable AI conversation that belongs to one Agent. Jidoka stores the Session
identity, title, status, metadata, and activity time.

### Message

One ordered, durable model-history item in a Session. A Message stores its
portable role and payload, request correlation, terminal request status, and
original occurrence time.

### Session Request

One accepted AI request saved before Jido executes it. It stores the client
idempotency key, exact Agent Operation identity, transcript publication state,
and result handoff state. A Chat handoff remains incomplete until its shared
room reply is durable.

### Selected Session

The portable `Jido.Session` value that Jidoka rebuilds from durable Messages
for one AI request. Jido AI returns only the entries added by that request.
Jidoka stores the message entries and rebuilds the selected Session again for
the next request.

## Agent Inbox

### Inbox

One durable Signal buffer for one Agent. The Agent ID is also
the Inbox ID. The Inbox accepts work while its live process is hibernated,
disabled, or stopped.

### Inbox Item

A complete `Jido.Signal` envelope stored for later consumption. Its Signal
source and Signal ID form the idempotency identity inside one Agent
Inbox.

### Claim

A short database lease that gives one consumer the right to process one Inbox
Item. One Agent can have only one current claim. An expired claim
makes the item available again.

### Dead Letter

An Inbox Item that cannot be delivered after its attempt limit, or that has a
permanent input error. A user can retry or discard it.

## Machine Operations

### Jidoka Operation

A versioned operation that Jidoka can make available to an Agent or a machine
client. The operation names its allowed principal kinds and surfaces. Its
handler calls the public Jidoka context that owns the business rule.

Registration does not expose an operation.

### Operation Surface

One adapter through which a Jidoka Operation is available. Current surfaces
are `jido_action` and `mcp`. An operation must list each allowed surface. No
surface is implied by registration.

## Agent Schedule

### Schedule

One durable delayed or recurring Signal for one Agent. Jido Scheduler owns the
definition, cron calculation, generation, and occurrence identity. Jidoka owns
the stored next occurrence and its delivery lease.

### Schedule Lease

A short database lease for one due occurrence. The coordinator delivers the
Signal directly to the stable Agent ID. It advances the schedule only after
successful delivery. An expired lease makes the same occurrence available for
retry.

## Relationships

The Stored View is the durable source for both the Derived View and the public
Agent identity. The Derived View is input to runtime work. The Runtime View is
an observation and never replaces the Stored View.

Jidoka owns Agent events and copied definition history. Jido owns checkpoint
data, process state, Hibernate, and Thaw. Jido Scheduler owns schedule rules and
occurrence identity. Jidoka owns durable schedule rows and delivery leases. A
state policy coordinates these authorities without transferring checkpoint
ownership to Jidoka.

Jidoka also owns durable AI Sessions, Session Requests, Messages, and Agent
Operations. Jido owns the runtime Turn that executes one request. A runtime
Turn is not a Jidoka Session record. A Session Request links transcript and
Chat publication to one exact Agent Operation without storing Jido checkpoint
data.

Jidoka owns Inbox storage, leases, delivery attempts, and lifecycle history.
The Inbox Delivery Coordinator claims work and submits each item through the
public durable Agent Operation API. The Inbox Item ID is the operation
idempotency identity. A restarted worker can resume a claim without applying
the Signal twice. The coordinator acknowledges the retained Jido result before
it completes or fails the Inbox Item.
