# Jidoka

Jidoka is an Agent server built on Jido. An Agent Definition is reusable. An
Agent is one durable use of a definition. Jidoka starts one Jido runtime. That
runtime supplies one DynamicSupervisor and one unique Agent Registry.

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
AshCloak and derives the authentication token signing key. A backup needs both
keys before it can expose a provider key.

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
saves provider credentials or creates the permanent Jido Agent. Local
development does not seed an owner or sample Agents. Desktop and hosted
artifacts use `/sign-in`. Both profiles use AshAuthentication password
sessions. Their public routes and callback prefix are shared. Their strategy
names stay separate so each profile can change independently. See
[authentication profiles](docs/operations/authentication.md).

## Public server API

`Jidoka` is the transport-neutral API. It can create, list, inspect, and call
Agents. It also returns the available Action descriptions and Agent pool status.
The LiveView is one client of this API. Future HTTP, socket, and DASP endpoints
must use the same API.

AI conversation history uses durable Sessions and ordered Messages.
`create_session/2`, `list_sessions/1`, `get_session/1`, and `close_session/1`
manage that history. A Session records the Agent stream version and Agent
definition version that existed when it started. `send_message/3` stops if the
Agent now uses a different definition. Otherwise, it rebuilds the selected
portable `Jido.Session`, calls the Agent, and stores the new message entries
from the reply. The selected Session does not enter Agent state. Runtime Turns
and checkpoint bytes remain owned by Jido and do not enter the Session tables.

`create_agent/1` validates and stores a disabled definition.
`enable_agent/1` enables it and materializes enabled definitions in Jido.
`create_and_enable_agent/1` is a convenience operation that does both. If
creation succeeds and Runtime reconciliation fails, its tagged error states
that the Agent is stored and enabled but is not materialized.

`revise_agent/3` replaces the complete canonical document of a disabled Agent.
It accepts `expected_stream_version` and a `state_policy` of `:preserve` or
`:reset`. `agent_definition_history/1` returns the accepted definition
versions. `restore_agent/3` copies one historical document to a new head
version. It does not move a version counter back. `set_agent_activation/3`
changes only the activation intent of a disabled Agent with a ready definition.

`hibernate_agent/2` saves state and stops an enabled Agent without changing its
stored intent. `thaw_agent/2` starts a hibernated Agent and waits for readiness.
A call also thaws a hibernated Agent. Hibernation does not add an Agent event or
change an Agent version. Normal eager or lazy activation applies during
reconciliation. Disable is separate. It removes the Agent from the live pool.

`Jidoka.call/4` and `Jidoka.deliver/3` have one transport-neutral success
contract: `{:ok, map}`. The map is Reply Signal data when the Agent emits a
`Jido.Agent.Directive.Reply`. Otherwise, it is the committed Agent data state.
These functions do not return the internal `Jido.Agent` struct. Clients that
used that struct must read the returned state map instead.

The durable Agent ID is also the ID in its stable `Jido.Agent.Ref`.
Hibernate and Thaw can replace the local process but cannot replace this ID.
Jido Scheduler owns schedule definitions, cron rules, generations, and
occurrence IDs. `Jidoka.Agents.Schedule` stores the durable next occurrence and
its lease. The schedule coordinator delivers a due Signal directly to the same
Agent ID. This starts or thaws that Agent when necessary. It acknowledges the
occurrence only after successful delivery. Hibernate and Thaw do not change
schedule rows. Disable prevents schedule delivery. Archive deletes the rows.

`disable_agent/1` commits disabled intent and removes the Agent from the live
pool. `archive_agent/1` removes a disabled Agent projection while keeping
its event history. Enable, disable, archive, and an unchanged revision are
idempotent.

Each Agent has one durable Inbox address:
`jidoka://agents/<agent-id>/ingress`. `put_inbox_signal/3`
stores a complete `Jido.Signal` envelope. The Agent ID, Signal source,
and Signal ID make the item idempotent. The buffer remains available while the
live process is stopped, disabled, or hibernated. `pause_inbox/1` and
`resume_inbox/1` control consumption. Terminal items can be retried or
discarded.

This change does not include automatic delivery or wake coordination. The
claim and lease fields support a later Agent Inbox plugin. That plugin can use
the existing Jido Scheduler plugin to check the buffer.

External producers send a structured CloudEvent to
`POST /api/agents/:agent_id/ingress/signals`. The route uses the
bearer token from `rotate_inbox_token/1`. Jidoka stores only the token hash. A
token rotation revokes the prior token.

An Agent creation request is one versioned JSON document. The document contains
an inline JSON Schema, initial state, and routes. Each route selects one Action
with a stable string ID. `Jidoka.Capabilities` maps that ID to an approved
Elixir Action module. An unknown Action ID makes the request fail. The Action
owns its input schema and execution. The Agent document owns its state schema.
Each approved Action also declares the state fields that it reads and writes.
Jidoka rejects a route when those requirements do not match the Agent state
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
activation, are stored with the Agent record. They are not part of version 1
of the portable product document.

## Stored, Derived, and Runtime authority

Each public Agent view has three sections:

- `stored` is the durable authority. It contains the canonical Agent document,
  stream version, definition version, definition status, enabled intent, and
  activation intent.
- `derived` is rebuildable. It contains the public contract and operations that
  Jidoka derives from the stored document.
- `runtime` is observed. It contains current materialization, process state,
  user state, and runtime error data from Jido.

Jidoka stores accepted product changes as append-only Agent events. The active
event types are `agent.created`, `agent.revised`, `agent.activation_changed`,
`agent.definition_prepared`, `agent.enabled`, `agent.disabled`, and
`agent.archived`. `jidoka_agents` is the rebuildable current projection of
`jidoka_agent_events`. An archived Agent is not present in the active
projection. Jido owns the Agent pool, unique process registration, and committed
runtime checkpoints. Jidoka does not read or write checkpoint bytes. Runtime
Signals, Hibernate, Thaw, and checkpoints do not enter the Agent event stream.
Calls do not change the stored initial state.

Chat rooms use the same Jido instance in the dedicated `"chat"` partition.
They are transient and do not use durable Agent checkpoints. Durable Agent
reconciliation uses only the default partition, so it cannot stop or count a
Chat room. A room ID can equal a durable Agent ID without an identity conflict.

### Version names

These values have separate purposes:

| Value | Purpose |
| --- | --- |
| Agent document `"version"` | Selects the portable Jidoka Agent document format. It is `1` for the current format. |
| `stored.stream_version` | Counts all accepted Agent events. `expected_stream_version` is the optimistic concurrency token for Agent commands. |
| `stored.definition_version` | Counts accepted canonical document heads. Only create, revise, and restore define this sequence. Use it to select definition history. |
| Agent event `subject_version` | Stores the same event-stream position as `stream_version` in an event row. |
| Agent event `event_version` | Selects the Agent event payload format. It is independent of both Agent counters. |
| Jido Agent `vsn` | Identifies a Jido Agent definition version. Data-defined Jidoka Agents use version `1`. |
| Jido checkpoint `version` | Selects the nested Agent checkpoint envelope format. Jido owns this value. |
| Jido persistence record `format` | Selects the outer persistence record format. Jido owns this value. |
| Jido persistence `revision` | Fences checkpoint writes and records committed Agent state progress. It is not an Agent event or definition version. |

Every accepted Agent event increases `stream_version`. Only a document revision
or restore increases `definition_version`. An activation change, enable,
disable, or definition preparation event does not increase
`definition_version`.

### Reset recovery

A definition reset uses two durable Agent events around one Jido checkpoint
operation. The revision or restore first sets `definition_status` to
`:reset_pending`. Jido then replaces the inactive checkpoint with the new
initial state. A final `agent.definition_prepared` event sets the status to
`:ready`.

A reset can stop after the first event or after checkpoint replacement. The
tagged `agent_definition_reset_pending` error contains the current Agent view
and `stream_version`. Keep the Agent disabled. Retry the same revision or
restore with `state_policy: :reset` and that value as
`expected_stream_version`. The retry is idempotent. Other Agent write commands
stay closed while the definition is pending. Do not edit Jido checkpoint bytes
or add a product event to finish recovery.

On startup, `Jidoka.Startup` checks the schema and asks `Jidoka.Agents` to
reconcile all enabled Agents through `Jidoka.Runtime`. A lazy Agent stays
dormant until the first call. Jido then restores its latest committed
checkpoint.

`Jidoka.Capabilities.Catalog` stores trusted Agent Definition, Action, Flow,
Plugin, schema, and atom references. The Catalog is immutable after startup.
Packaged entries and compile-selected configuration entries are available
again after a Catalog restart. Catalog Agent Definitions are read-only. They
do not create Agent records. `Jidoka.instantiate_agent/2` builds and validates
one independent Agent document from a selected definition. Each call copies
the definition and requires a unique Agent ID. The new Agent has no durable
ownership link to the Catalog entry. The onboarding workflow uses the ReAct
Agent Definition to create `jido` as the first durable Agent.

## Storage targets

Jidoka builds one fixed store into each artifact:

- No `MIX_TARGET` uses the Desktop target in development and test.
- `MIX_TARGET=server` uses AshPostgres and `Jidoka.Repo.Postgres`.
- `MIX_TARGET=desktop` uses AshSqlite and `Jidoka.Repo.Sqlite`.

A production build must set `MIX_TARGET` to `server` or `desktop`.

The Desktop database is `$JIDO_HOME/state/jidoka.sqlite3`; the default home is
`~/.jido`. A request or Agent cannot select or change the store. There is no
Desktop-to-Server synchronization in this release.

Jidoka Agents and Agent events use Ash resources. Jido runtime checkpoint bytes
use the official `AshJido.Persistence.Adapter` against the same selected Repo.
The `jido_persistence_records` table remains the byte store. The consolidated
Jido target writes record format 3. It does not read the format-1 records from
the earlier locked runtime. This local upgrade leaves existing data untouched.
Use isolated test data for verification. A supported upgrade or a separately
approved fresh-data policy is required before use with existing installations.

This schema is a clean break for an unreleased product. It does not upgrade a
prior product schema. Use a fresh Server database or reset the Desktop data
before you start this version. No rename or upgrade migration exists.

Server migration is an explicit release operation. Desktop must start through
the packaged `bin/desktop` launcher, which prepares the data path and runs
migrations before application startup. The Desktop Repo uses one connection.
See [the storage operations guide](docs/operations/storage.md) for fresh setup,
reset, backup, restore, schema check, and audit steps.

## Machine operation catalog

`JidokaOps` owns the curated operation catalog for Jido Actions and MCP tools.
Registration does not expose an operation. Each operation names its allowed
principal kinds and surfaces. See the
[JidokaOps architecture guide](docs/architecture/jidoka-ops.md).

## Jido AI compatibility

The durable Jido contract also supports a neutral definition produced by
`Jido.AI.Authoring`. The compatibility test proves that its AI profile and
ordinary committed state survive a runtime restart without a model call. The
first Jidoka product document supports Action routes only. AI authoring is a
separate product contract. A second compatibility test restores a ReAct tool
review wait and completes it. Jido owns the checkpoint format and uses Runic
frontier hydration, so Jidoka does not add another AI checkpoint layer.
