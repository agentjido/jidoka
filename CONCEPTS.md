# Concepts

Shared domain vocabulary for this project — entities, named processes, and
status concepts with project-specific meaning. Seeded with core domain
vocabulary, then accretes as ce-compound and ce-compound-refresh process
learnings; direct edits are fine. Glossary only, not a spec or catch-all.

## Agent authoring

### Operator

The built-in Agent for a Jidoka installation. The owner sets its display name
and connects a model during setup. The default name is `Jido`. Its stored
Agent ID is `operator`.

### Agent Definition

The canonical JSON document for a stable Agent ID. It contains product
metadata and a portable Jido v3 definition.

### Capability

A trusted catalog item for an exact string ID and integer version. Examples
include a Plugin, Action, Flow, or schema.

### Agent Template

A trusted catalog definition that can supply the first draft for a new Agent
ID. An author can also start with a blank definition.

### Definition Revision

One accepted Agent document at one version. The latest revision is the
current definition. `stream_version` is the concurrency token.
`definition_version` is the history position. Both advance together in the
definition-only store. A restore copies a historical document into a new
revision and records the source version.

## Agent Runtime

### Agent Instance

One durable execution identity for an Agent ID. Runtime pins the instance to a
saved Definition Revision. Jido owns the live activation, its checkpoint, and
the state that a Turn changes. A caller can passivate the instance and later
restore it at the same address.

### Inbox

One durable queue for Signals and Session messages for an Agent instance. The
Inbox can accept work while its Agent is passivated or delivery is paused.

### Inbox Item

One accepted input and its durable receipt. The Inbox assigns the item a
position and pins it to the applied definition. Its item ID identifies the
Jido Turn. A repeated input with the same key returns the same receipt.

### Retained Turn Result

The terminal result that Jido keeps until Runtime acknowledges it. Runtime
saves the Inbox outcome and any Session changes before it acknowledges the
result. An uncertain delivery holds its position until Runtime can confirm its
state.

### Session

A private AI conversation bound to one instance and definition revision.
Runtime saves a versioned `Jido.Session` with its Thread. Each request uses the
latest saved Thread. The AI Plugin supplies the new entries for that request.

### Legacy Session Request

A retained record from the earlier execution path. Existing Session history
remains readable. Managed work uses Inbox items for request identity and
publication.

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
