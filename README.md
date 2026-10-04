# Jidoka

Jidoka is an agent server built on Jido. It starts one Jido instance and one
empty, lazy root topology. Agent definitions enter that topology as stored data.
No Alice, Bob, or Charlie Agent is compiled into the topology.

## Run the sample

```sh
mix setup
mix phx.server
```

Open [localhost:4000/agents](http://localhost:4000/agents). Create a sample
Agent and call it. Stop and start the server. The Agent definition returns as a
dormant topology member. The next call restores its committed state and starts
its process.

Set `JIDOKA_DATABASE` to use a separate PostgreSQL database in development:

```sh
JIDOKA_DATABASE=jidoka_dev_example mix ecto.create
JIDOKA_DATABASE=jidoka_dev_example mix ecto.migrate
JIDOKA_DATABASE=jidoka_dev_example mix phx.server
```

## Public server API

`Jidoka` is the transport-neutral API. It can create, list, inspect, and call
Agents. It also returns the safe capability catalog and topology status. The
LiveView is one client of this API. Future HTTP, socket, and DASP endpoints must
use the same API.

An Agent creation request uses string IDs for its Agent type, schema, Actions,
routes, and external identity. `Jidoka.Capabilities` owns one static manifest.
It builds both the private Jido Codec Registry and the safe public catalog.
Stored data cannot add code to this manifest.

Capability IDs are a durable contract:

- Use versioned, application-owned IDs.
- Do not change the meaning or kind of an existing ID.
- Keep an old ID available while stored records use it.
- Add a new versioned ID when code or schema meaning changes.
- Do not create atoms or module names from request or stored text.

The approved Action list is independent of one Agent template. A definition
can select a supported schema and use several compatible Actions and routes.

## Persistence and cutover

Jidoka configures `Jido.Persistence.Ecto` with `Jidoka.Repo`. The Ecto table is
a byte store. Jido owns the topology target and Agent checkpoint formats.

Current neutral Agent and topology records use the stable Registry. Older raw
neutral records and older topology target formats fail closed. Jido does not
delete or replace them. Stop old writers and back up the database before a
format migration or prototype reset. Do not start an older Jido binary after a
new-format write unless a reverse migration exists.

## Jido AI compatibility

The durable Jido contract also supports a neutral definition produced by
`Jido.AI.Authoring`. The test suite proves that this definition, its AI profile,
and ordinary committed state survive a runtime restart without a model call.
Jidoka does not yet expose AI profiles in its public creation request. The next
step is to add versioned AI profile, model-role, tool, and schema capabilities
to the same static manifest. Stored text must continue to select only those
approved values.
