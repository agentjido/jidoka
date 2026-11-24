# Jidoka

Jidoka authors and stores Agent definitions using Jido v3. Each definition has
a stable ID and a revision history.

## Local development

Start PostgreSQL on `localhost:5432`. Use the `postgres` development user
with the `postgres` password. Run `mix setup` once for a new checkout to
create and migrate `jidoka_dev`. Then start Phoenix.

```sh
mix setup
mix phx.server
```

Open [localhost:4000](http://localhost:4000). Follow the first-run guide if
Jidoka opens it. Run `mix precommit` before you finish a change.

Use advanced workflows only when the task explicitly calls for them.
[Storage operations](docs/operations/storage.md) and
[macOS Desktop packaging](rel/app/README.md) cover those procedures.

## Jido packages

`mix setup` installs the pinned Jido packages.

| Package | Use in Jidoka |
| --- | --- |
| `jido` | Agent definitions, the portable codec, and native Plugins |
| `ash_jido` | Jido checkpoints in the selected Ash store |
| `jido_chat` | Rooms and message history |
| `jido_connect` | Actions from trusted connector packages |
| `jido_harness` | Local model connection detection |
| `jido_realm` | Realm host services. Trusted host code selects the provider and policy for each Realm. |
| `jido_ui` | UI definitions and LiveView rendering for use by host screens |
| `jido_memory` | Memory collections for Agents that declare `Jido.Memory.Plugin` |

`jido_studio` needs a Jido v3 port before Jidoka can load it. Studio 1.0
requires Jido 2.4 and the separate `jido_ai` package.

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
saves provider credentials. Setup opens the Agent definition workbench.
Desktop and hosted
artifacts use `/sign-in`. Both profiles use AshAuthentication password
sessions. Their public routes and callback prefix are shared. Their strategy
names stay separate so each profile can change independently. See
[authentication profiles](docs/operations/authentication.md).

## Agent definition API

Use the public `Jidoka` API to search the capability catalog, preview a
definition, and save a revision.

```elixir
{:ok, page} =
  Jidoka.agent_authoring_options(%{"kind" => "plugin", "query" => "chat", "limit" => 10})

{:ok, draft} =
  Jidoka.preview_agent_definition({:new, %{"id" => "research", "name" => "Research"}})

{:ok, revision} = Jidoka.create_agent(draft.document)

{:ok, edit} =
  Jidoka.preview_agent_definition({:edit, revision.id, %{"description" => "Summarizes notes."}})

{:ok, _} =
  Jidoka.revise_agent(revision.id, edit.document,
    expected_stream_version: edit.base_stream_version
  )
```

`get_agent_definition/1` and `list_agent_definitions/0` read the current
revisions. `agent_definition_history/1` lists the history. `restore_agent/3`
copies a historical document into a new revision.

The Agent workbench at `/agents` supports blank definitions, JSON editing,
and revision restore. See the [capability catalog](docs/architecture/capabilities.md)
for prompt authoring and Plugin configuration.

## Storage targets

Jidoka builds one fixed store into each artifact:

- Local development uses PostgreSQL. The default test database uses SQLite.
- `MIX_TARGET=server` uses AshPostgres and `Jidoka.Repo.Postgres`.
- `MIX_TARGET=desktop` uses AshSqlite and `Jidoka.Repo.Sqlite`.

A production build must set `MIX_TARGET` to `server` or `desktop`.

The packaged Desktop database is `$JIDO_HOME/state/jidoka.sqlite3`. Its default
home is `~/.jido`. A request or Agent cannot select or change the store. There
is no Desktop-to-Server synchronization in this release.

Agent definitions use one append-only Ash table,
`jidoka_agent_revision`. Use a fresh database for this schema.
Release startup rejects a database with the previous Agent schema.

Server migration is an explicit release operation. Start a packaged Desktop
release through `bin/desktop`. The launcher prepares the data path and runs
migrations before application startup. The Desktop Repo uses one connection.
See [the storage operations guide](docs/operations/storage.md) for fresh setup,
reset, backup, restore, schema check, and audit steps.
