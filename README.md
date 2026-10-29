# Jidoka

Jidoka is an Actor server built on Jido. It starts one Jido instance. That
instance supplies one DynamicSupervisor and one unique Agent Registry. Stored
Actor definitions start as Jido Agents in this pool.

## Run locally

A normal checkout uses the local, unencrypted Turso database. It does not need
PostgreSQL or a target variable.

```sh
mix setup
mix phx.server
```

Open [localhost:4000](http://localhost:4000). A new database opens the guided
first-run flow. Start the default Jido agent, review the system scan, register
the owner, and connect a model if the scan does not find one. Jidoka then opens
the normal workbench with Jido selected.

Use the Server target only when you want to develop against PostgreSQL:

```sh
MIX_TARGET=server JIDOKA_DATABASE=jidoka_dev_example mix setup
MIX_TARGET=server JIDOKA_DATABASE=jidoka_dev_example mix phx.server
```

## macOS Desktop app

Jidoka includes a menu bar app that owns a packaged Desktop release. The app
starts Jidoka on `127.0.0.1:32124` and stores Desktop data in `~/.jido`.

Build the current source, install it in `~/Applications/Jidoka.app`, and open
it:

```sh
rel/app/jidoka.sh push
```

The menu can open Jidoka or its Settings page, start or stop the BEAM service,
restart it, and open its log or data directory. See
[`rel/app/README.md`](rel/app/README.md) for build and install options.

## Provider credentials

The first-run guide asks for a provider key only when it cannot use a compatible
configured model. After setup, open `/settings` to replace or remove a key.
Jidoka uses AshCloak to encrypt each key with AES-256-GCM before it writes the
key to the selected database. The UI does not return a saved key to the browser.

On macOS, the Desktop menu app creates two keys in the login Keychain and
passes them only to the packaged BEAM process. Both entries use service
`dev.jido.Jidoka`. Account `database-encryption-key-v1` protects the complete
Turso database. Account `credential-vault-key-v1` protects provider keys with
AshCloak. A backup needs both keys before it can expose a provider key.

Set a provider environment variable to override a saved credential. Supported
variables are `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GOOGLE_API_KEY`, and
`GROQ_API_KEY`. A Server release also requires `JIDOKA_VAULT_KEY` as a Base64
encoded 32-byte key. For example:

```sh
openssl rand -base64 32
```

Development can continue to use the local `.env` file. Packaged Desktop
releases do not depend on a terminal environment or `.env` file.

## Authentication

Jidoka is single-user. The guided first-run flow registers the owner before it
saves provider credentials or creates the permanent Jido Actor. Local
development does not seed an owner or sample Actors. Desktop and hosted
artifacts use `/sign-in`. Both profiles use AshAuthentication password
sessions. Their public routes and callback prefix are shared. Their strategy
names stay separate so each profile can change independently. See
[authentication profiles](docs/operations/authentication.md).

## Public server API

`Jidoka` is the transport-neutral API. It can create, list, inspect, and call
Actors. It also returns the available Action descriptions and Agent pool status.
The LiveView is one client of this API. Future HTTP, socket, and DASP endpoints
must use the same API.

AI conversation history uses durable Sessions and ordered Messages.
`create_session/2`, `list_sessions/1`, `get_session/1`, and `close_session/1`
manage that history. A Session records the Actor stream version and Agent
definition version that existed when it started. `send_message/3` stops if the
Actor now uses a different definition. Otherwise, it rebuilds the selected
portable `Jido.Session`, calls the Actor, and stores the new message entries
from the reply. The selected Session does not enter Agent state. Runtime Turns
and checkpoint bytes remain owned by Jido and do not enter the Session tables.

`create_actor/1` validates and stores a disabled definition.
`enable_actor/1` enables it and materializes enabled definitions in Jido.
`create_and_enable_actor/1` is a convenience operation that does both. If
creation succeeds and Runtime reconciliation fails, its tagged error states
that the Actor is stored and enabled but is not materialized.

`revise_actor/3` replaces the complete canonical document of a disabled Actor.
It accepts `expected_stream_version` and a `state_policy` of `:preserve` or
`:reset`. `actor_definition_history/1` returns the accepted definition
versions. `restore_actor/3` copies one historical document to a new head
version. It does not move a version counter back. `set_actor_activation/3`
changes only the activation intent of a disabled Actor with a ready definition.

`hibernate_actor/2` saves state and stops an enabled Actor without changing its
stored intent. `thaw_actor/2` starts a hibernated Actor and waits for readiness.
A call also thaws a hibernated Actor. Hibernation does not add an Actor event or
change an Actor version. Normal eager or lazy activation applies during
reconciliation. Disable is separate. It removes the Actor from the live pool.

`disable_actor/1` commits disabled intent and removes the Actor from the live
pool. `archive_actor/1` removes a disabled Actor projection while keeping
its event history. Enable, disable, archive, and an unchanged revision are
idempotent.

An Actor creation request is one versioned JSON document. The document contains
an inline JSON Schema, initial state, and routes. Each route selects one Action
with a stable string ID. `Jidoka.Capabilities` maps that ID to an approved
Elixir Action module. An unknown Action ID makes the request fail. The Action
owns its input schema and execution. The Actor document owns its state schema.
Each approved Action also declares the state fields that it reads and writes.
Jidoka rejects a route when those requirements do not match the Actor state
schema. This check prevents a valid document from failing only after its first
runtime call. An Action must also declare each schema refinement that its writes
preserve. Jidoka rejects an unproved refinement on a written field.

Action IDs are a durable product contract:

- Use versioned, application-owned IDs.
- Do not change the meaning of an existing ID.
- Keep an old ID available while stored records use it.
- Add a new versioned ID when Action behavior changes.
- Do not create atoms or module names from request or stored text.

The inline schema and initial state remain plain JSON data. Jidoka validates
them and derives a trusted Jido Agent value. Jido does not know the product
document format. Deployment settings, such as enabled state and eager or lazy
activation, are stored with the Actor record. They are not part of version 1
of the portable product document.

## Stored, Derived, and Runtime authority

Each public Actor view has three sections:

- `stored` is the durable authority. It contains the canonical Actor document,
  stream version, definition version, definition status, enabled intent, and
  activation intent.
- `derived` is rebuildable. It contains the public contract and operations that
  Jidoka derives from the stored document.
- `runtime` is observed. It contains current materialization, process state,
  user state, and runtime error data from Jido.

Jidoka stores accepted product changes as append-only Actor events. The active
event types are `actor.created`, `actor.revised`, `actor.activation_changed`,
`actor.definition_prepared`, `actor.enabled`, `actor.disabled`, and
`actor.archived`. `jidoka_actors` is the rebuildable current projection of
`jidoka_actor_events`. An archived Actor is not present in the active
projection. Jido owns the Agent pool, unique process registration, and committed
runtime checkpoints. Jidoka does not read or write checkpoint bytes. Runtime
Signals, Hibernate, Thaw, and checkpoints do not enter the Actor event stream.
Calls do not change the stored initial state.

### Version names

These values have separate purposes:

| Value | Purpose |
| --- | --- |
| Actor document `"version"` | Selects the portable Jidoka Actor document format. It is `1` for the current format. |
| `stored.stream_version` | Counts all accepted Actor events. `expected_stream_version` is the optimistic concurrency token for Actor commands. |
| `stored.definition_version` | Counts accepted canonical document heads. Only create, revise, and restore define this sequence. Use it to select definition history. |
| Actor event `subject_version` | Stores the same event-stream position as `stream_version` in an event row. |
| Actor event `event_version` | Selects the Actor event payload format. It is independent of both Actor counters. |
| Jido Agent `vsn` | Identifies a Jido Agent definition version. Data-defined Jidoka Actors use version `1`. |
| Jido checkpoint `version` | Selects the nested Agent checkpoint envelope format. Jido owns this value. |
| Jido persistence record `format` | Selects the outer persistence record format. Jido owns this value. |
| Jido persistence `revision` | Fences checkpoint writes and records committed Agent state progress. It is not an Actor event or definition version. |

Every accepted Actor event increases `stream_version`. Only a document revision
or restore increases `definition_version`. An activation change, enable,
disable, or definition preparation event does not increase
`definition_version`.

### Reset recovery

A definition reset uses two durable Actor events around one Jido checkpoint
operation. The revision or restore first sets `definition_status` to
`:reset_pending`. Jido then replaces the inactive checkpoint with the new
initial state. A final `actor.definition_prepared` event sets the status to
`:ready`.

A reset can stop after the first event or after checkpoint replacement. The
tagged `actor_definition_reset_pending` error contains the current Actor view
and `stream_version`. Keep the Actor disabled. Retry the same revision or
restore with `state_policy: :reset` and that value as
`expected_stream_version`. The retry is idempotent. Other Actor write commands
stay closed while the definition is pending. Do not edit Jido checkpoint bytes
or add a product event to finish recovery.

On startup, `Jidoka.Startup` checks the schema and asks `Jidoka.Actors` to
reconcile all enabled Actors through `Jidoka.Runtime`. A lazy Actor stays
dormant until the first call. Jido then restores its latest committed
checkpoint.

`Jidoka.Capabilities.Catalog` stores the trusted Agent, Action, Flow, Plugin,
schema, and atom references. Catalog Agents are read-only definitions. They do
not create Actor records. `Jidoka.Capabilities.instantiate_agent/2` builds one
Actor document from a selected Catalog Agent. The onboarding workflow uses the
ReAct Agent definition to create `jido` as the first durable Actor.

## Storage targets

Jidoka builds one fixed store into each artifact:

- No `MIX_TARGET` uses the Desktop target in development and test.
- `MIX_TARGET=server` uses AshPostgres and `Jidoka.Repo.Postgres`.
- `MIX_TARGET=desktop` uses AshSqlite and `Jidoka.Repo.Sqlite`.

A production build must set `MIX_TARGET` to `server` or `desktop`.

The Desktop database is `$JIDO_HOME/state/jidoka.sqlite3`; the default home is
`~/.jido`. A request or Actor cannot select or change the store. There is no
Desktop-to-Server synchronization in this release.

Jidoka Actor definitions and events use Ash resources. Jido runtime checkpoint
bytes use the official `AshJido.Persistence.Adapter` against the same selected
Repo. The existing `jido_persistence_records` table and its byte format do not
change.

This schema is a clean break for an unreleased product. It does not open a
database that has the old Agent-named product tables. It also does not upgrade
an earlier Actor schema that is missing the current version or definition
status fields. Use a fresh Server database or reset the Desktop data before you
start this version. No rename or upgrade migration exists.

Server migration is an explicit release operation. Desktop must start through
the packaged `bin/desktop` launcher, which prepares the data path and runs
migrations before application startup. The Desktop Repo uses one connection.
See [the storage operations guide](docs/operations/storage.md) for fresh setup,
reset, backup, restore, schema check, and audit steps.

## Jido AI compatibility

The durable Jido contract also supports a neutral definition produced by
`Jido.AI.Authoring`. The compatibility test proves that its AI profile and
ordinary committed state survive a runtime restart without a model call. The
first Jidoka product document supports Action routes only. AI authoring is a
separate product contract. A second compatibility test restores a ReAct tool
review wait and completes it. Jido owns the checkpoint format and uses Runic
frontier hydration, so Jidoka does not add another AI checkpoint layer.
