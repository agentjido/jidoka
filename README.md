# Jidoka

Jidoka is a Phoenix application for authoring and running Jido v3 Agents. It
stores Agent definitions with stable IDs and revision history. It also provides
Chat and Link APIs for interacting with running Agents.

## Install in a Phoenix application

The `jidoka` 1.0 Hex release is in preparation. When it is available, add
`{:jidoka, "~> 1.0"}` to the host's Mix dependencies. Follow the
[Phoenix installation guide](docs/operations/embedded.md) to set up the
database, runtime, and routes.

Jidoka 1.0 changes the public API and database schema from the 0.x Hex
package. Use a fresh Jidoka database for the 1.0 installation.

## Local development

Use Elixir 1.19 or later. Start PostgreSQL on `localhost:5432`. Use the
`postgres` development user with the `postgres` password. Run `mix setup`
once for a new checkout to create and migrate `jidoka_dev`. Then start Phoenix.

```sh
mix setup
mix phx.server
```

Open [localhost:4000](http://localhost:4000). Follow the first-run setup if
Jidoka opens it. Run `mix precommit` before you finish a change.

Use advanced workflows only when the task explicitly calls for them.
[Storage operations](docs/operations/storage.md) and
[macOS Desktop packaging](rel/app/README.md) cover those procedures.
See [Contributing](CONTRIBUTING.md) for quality checks and the release process.

## Embed in a Phoenix application

Add the Jidoka runtime child to your application and mount its routes with
`jidoka_routes "/jidoka"`. Your Phoenix endpoint serves the routes and
LiveViews. Jidoka uses a separate PostgreSQL database and a pinned migration
version.
See the [Pickle integration guide](docs/operations/embedded.md).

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

During first-run setup, the owner can add a provider key. After setup, open
`/settings` to replace or remove a key.
Jidoka uses AshCloak to encrypt each key with AES-256-GCM before it writes the
key to the selected database. The UI does not return a saved key to the browser.

On macOS, the Desktop menu app creates two keys in the login Keychain and
passes them only to the packaged BEAM process. Both entries use service
`dev.jido.Jidoka`. Account `database-encryption-key-v1` protects the complete
Turso database. Account `credential-vault-key-v1` protects provider keys with
AshCloak and derives the authentication token signing key. A backup needs both
keys before it can expose a provider key.

Set a provider environment variable to override a saved credential.
Settings shows the variable name and its source. A Server release also
requires `JIDOKA_VAULT_KEY` as a Base64 encoded 32-byte key. For example:

```sh
openssl rand -base64 32
```

In development, `mix phx.server` loads the local `.env` file at startup.
Restart Phoenix after you change this file. A variable in the launch
environment takes priority over a variable in the file. Use Settings to
save provider keys in packaged Desktop releases.

## Authentication

Jidoka is single-user. The owner names the built-in Operator and connects a
model during first run. Setup opens a private Chat with the Operator. Desktop and
Hosted use `/sign-in`. Desktop uses the local device to start a session.
Standalone development can use a one-use link from `/dev/mailbox`.
Hosted installations can enable email links, GitHub, and Google. An embedded
Phoenix app can use its own sign-in and bind its authorized account to the
Jidoka owner. The owner can issue scoped Link credentials from Settings.
[Authentication guide](docs/operations/authentication.md)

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

### Build an Agent from the Operator chat

Set `JIDOKA_OPERATOR_AGENT_IDS` to a comma-separated list of exact Agent IDs
when you start Jidoka. For a local example, run
`JIDOKA_OPERATOR_AGENT_IDS=notes-summarizer mix phx.server`.

In `/agents/operator`, ask the Operator to create and start Notes Summarizer.
The `build-agent` skill uses JidokaLink to save a chat Agent and start its
saved revision. The Agent uses the Operator's model unless you select a
different one. After the Operator reports that the Agent is active, open a
new direct message with Notes Summarizer.

## Realms

Use `Jidoka.create_realm/3`, `get_realm/1`, `list_realms/0`, and
`update_realm/2` to manage Realm definitions in the database. The built-in
`local-files` profile is the default. Existing Realms use this profile after
migration and keep their file paths and access settings.

Use `Jidoka.create_realm_profile/4`, `get_realm_profile/1`,
`list_realm_profiles/0`, and `update_realm_profile/3` to manage named profiles.
Select one with `Jidoka.create_realm("research", %{}, profile_id: "review")`.
A local profile with `%{"access" => "read_only"}` limits every Realm that uses
it to read access. Changes to a named profile apply to future opens and
bindings. The built-in profile is fixed.

`Jidoka.Realm.open/1` opens a host file handle. Trusted runtime code can use
`Jidoka.Realm.binding/1` to supply a binding for an authorized Agent's named
`:files` Realm. Files are stored under `$JIDOKA_HOME/realms/<id>`. Set
`JIDOKA_HOME` to a persistent directory on a packaged Server.

Closing a handle preserves the files. `Jidoka.archive_realm/1` blocks new
opens and bindings. `Jidoka.restore_realm/1` makes the Realm available again.
An issued handle or binding keeps its permissions until its consumer closes
or discards it.

## Storage targets

Jidoka builds one fixed store into each artifact:

- Local development uses PostgreSQL. The default test database uses SQLite.
- `MIX_TARGET=server` uses AshPostgres and `Jidoka.Repo.Postgres`.
- `MIX_TARGET=desktop` uses AshSqlite and `Jidoka.Repo.Sqlite`.

A production build must set `MIX_TARGET` to `server` or `desktop`.

The packaged Desktop database is `$JIDOKA_HOME/state/jidoka.sqlite3`. Its default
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
