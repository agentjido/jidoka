# Concepts

Shared domain vocabulary for this project — entities, named processes, and
status concepts with project-specific meaning. Seeded with core domain
vocabulary, then accretes as ce-compound and ce-compound-refresh process
learnings; direct edits are fine. Glossary only, not a spec or catch-all.

## Actor Definition Domain

### Actor

A data-defined agent entity whose durable product definition and desired
availability belong to Jidoka, while its execution belongs to Jido.

### Stored View

The durable Actor authority, including its canonical document, definition
history position, event-stream position, readiness, and desired availability.

### Derived View

A rebuildable value made from the Stored View for validation and runtime use;
it is not a second durable authority.

### Runtime View

A current observation of the Actor in Jido, including whether it is absent,
dormant, hibernated, running, or unavailable.

### Stream Version

The ordered position of an Actor event and the concurrency token for durable
Actor commands.

Every accepted Actor event advances this value, including events that do not
change the canonical definition.

### Definition Version

The ordered position of a canonical Actor document in its append-only
definition history.

Only a new accepted definition advances this value. A restore copies a
historical definition into a new head instead of moving the value backward.

### Definition Status

The readiness of the current Actor definition for runtime availability.

A definition remains unavailable while its reset preparation is incomplete.

### State Policy

The rule that says whether a definition change keeps compatible saved runtime
state or replaces it with the new definition's initial state.

## Runtime Lifecycle

### Hibernate

A runtime-only transition that checkpoints and stops an Agent in the pool
without changing durable Actor intent or Actor versions.

### Thaw

A runtime-only transition that restores a hibernated Agent in the pool and
waits for it to become ready without changing durable Actor intent or Actor
versions.

## AI Session History

### Session

A durable AI conversation that belongs to one Actor. Jidoka stores the Session
identity, title, status, metadata, and activity time.

### Message

One ordered, durable model-history item in a Session. A Message stores its
portable role and payload, request correlation, terminal request status, and
original occurrence time.

### Selected Session

The portable `Jido.Session` value that Jidoka rebuilds from durable Messages
for one AI request. Jido AI returns only the entries added by that request.
Jidoka stores the message entries and rebuilds the selected Session again for
the next request.

## Relationships

The Stored View is the durable source for both the Derived View and the public
Actor identity. The Derived View is input to runtime work. The Runtime View is
an observation and never replaces the Stored View.

Jidoka owns Actor events and definition history. Jido owns checkpoint data,
process state, Hibernate, and Thaw. A state policy coordinates these authorities
without transferring checkpoint ownership to Jidoka.

Jidoka also owns durable AI Sessions and Messages. Jido owns the runtime Turn
that executes one request. A runtime Turn is not a Jidoka Session record.
