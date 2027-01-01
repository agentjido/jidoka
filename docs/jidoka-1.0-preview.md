# Jidoka 1.0 (unreleased)

This guide describes the unreleased Jidoka 1.0 on `main`. The
[README](../README.md) documents the latest Hex release, 0.9.0. This guide
becomes the README when 1.0 ships.

Jidoka is a Phoenix application for one owner to build, run, and talk to Jido v3
Agents. You can run it as a standalone server, embed it in a Phoenix
application, or package it as a macOS desktop app.

## Install paths

| Path | Use it when | Start here |
| --- | --- | --- |
| Library | Your Phoenix app hosts Jidoka. The host owns the endpoint and sign-in. Jidoka can share the host AshPostgres Repo. | [Embed in a Phoenix application](#embed-in-a-phoenix-application). The Hex 1.0 release is in preparation. |
| Server | You run Jidoka as a standalone web service. The Server release uses PostgreSQL and an S3-compatible object store. | [Build and run a Server release](#run-a-server-release). |
| Desktop | You run Jidoka locally with a menu bar app, an encrypted database, and bundled file storage. | [Build and install on macOS](../rel/app/README.md). Signed macOS and Windows downloads are planned. |

## Local development

Use Elixir 1.19 with OTP 28 or Elixir 1.20 with OTP 29. Install Git,
Hex, Rebar3, `make`, and a C++17 compiler. Run these commands from the
Jidoka directory in a fresh clone. You do not need PostgreSQL or local
copies of the SDK repositories for this check.

```sh
mix deps.get
mix compile --warnings-as-errors
```

To run the application, start PostgreSQL on `localhost:5432`. Use the
`postgres` development user with the `postgres` password. Then run these
commands.

```sh
mix setup
mix phx.server
```

`mix setup` installs dependencies, creates and migrates `jidoka_dev`, creates
the development owner, and builds the web assets. You can run it again after
you pull changes. It keeps the existing owner and data. `mix phx.server`
starts Phoenix and watches for asset changes.

1. Open [Jidoka](http://localhost:4000) and select **Get a sign-in link** for
   `owner@jidoka.test`. Development has no mail delivery, so Jidoka shows the
   link on the page.
2. Select **Open sign-in link**, and then select **Sign in**.
3. Name the Operator.
4. Select an inference source and a model to finish setup. Jidoka opens a
   private chat with its built-in Operator.

If port 4000 is in use, run `PORT=4001 mix phx.server` and open port 4001 in
the browser. Sign-in links use the selected port.

Run `mix precommit` before you finish a change. See the
[contribution guide](../CONTRIBUTING.md) for quality checks and the release process.

See the [plan index](plans/README.md) for current checks and historical decisions.

## Work with Agents

- **Chat.** A chat is a direct message with one Agent or a room with several
  participants. Each has one address at `/chat/:room`. Use `/chat/dm/:agent`
  to open the direct message with an Agent, such as `/chat/dm/operator`.
  Jidoka saves room membership and message history.
- **Build.** Use the Agent workbench at `/agents` to create or edit a JSON
  definition. Definitions can use Actions and Plugins from the trusted catalog.
  Each Agent keeps a stable ID and a revision history that you can inspect and
  restore. See the [capability catalog](architecture/capabilities.md).
- **Run.** Activate a saved revision to run the Agent. Jidoka manages its
  runtime state and the Sessions that supply conversation history to the model.
  Give an Agent access to a Realm when it needs files that it can use again in
  later runs.
- **Connect.** Elixir hosts call the public `Jidoka` API. External clients
  can send Jido Signals through Link with credentials scoped to specific
  operations and targets.

### Schedule an Agent prompt

Open **Settings → Agent schedules** to enable the Operator's five-minute
status check. Jidoka saves each prompt and reply in the direct message with
that Agent. Open it from Settings.

To schedule another AI Agent, add `schedules` to its definition in the Agent
workbench. The Operator can also propose this change for your approval.

```json
{
  "schedules": [
    {
      "id": "daily-review",
      "cron": "0 14 * * 1-5",
      "prompt": "Review open items and report what needs attention."
    }
  ]
}
```

Use five cron fields. Times default to UTC. An optional `timezone` can name a
time zone supported by the host's time zone database.

Enable each schedule in Settings after you save the definition. A change to
the schedule requires you to enable it again. Jidoka skips times that pass
while it is off or while a reply in that conversation is still pending.
Disabling a schedule stops future prompts. Replies already queued continue.

## Embed in a Phoenix application

The `jidoka` 1.0 Hex release is in preparation. Use the source checkout to try
this version. See the [Hex package](https://hex.pm/packages/jidoka).

When 1.0 is available, add `{:jidoka, "~> 1.0"}` to the host's Mix
dependencies. Add `Jidoka.Supervisor` to the host supervision tree and use
`jidoka_routes/2` to mount the routes. The host's Phoenix endpoint serves the
routes and LiveViews. For a new Ash project, set
`config :jidoka, repo: MyApp.Repo`. Start the host Repo before Jidoka and
pin the Jidoka version in a host migration. A dedicated Repo is optional. See the [Phoenix installation guide](operations/embedded.md).

Jidoka 1.0 changes the public API and database schema from the 0.x Hex
package. Use a fresh Jidoka database for the 1.0 installation.

## Run a Server release

From the repository root, build the `jidoka_server` Mix release for the
server's operating system and architecture.

```sh
export MIX_TARGET=server MIX_ENV=prod
mix deps.get
mix assets.setup
mix compile
mix assets.deploy
mix release jidoka_server
```

On the server, configure PostgreSQL, an S3-compatible object store, the vault
key, and the public URL. From the release directory, run `bin/migrate` and
`bin/schema_check`. Set `PHX_SERVER=true` and run `bin/jidoka_server start`.
See the [storage operations guide](operations/storage.md) and the
[hosted sign-in settings](operations/authentication.md).

## Jido packages

Mix fetches the SDK packages from the Git revisions in `mix.exs`. Leave
`JIDO_LOCAL_PATH` and `JIDOKA_UI_LOCAL_PATH` unset to use those revisions.
Run `mix deps.get --check-locked` to verify the lockfile.

| Package | Use in Jidoka |
| --- | --- |
| `jido` | Agent definitions, the portable codec, and native Plugins |
| `ash_jido` | Jido checkpoints in the selected Ash store |
| `jido_chat` | Rooms and message history |
| `jido_connect` | Actions from trusted connector packages |
| `jido_harness` | Local model connection detection |
| `jido_realm` | Realm host services, Shell and VFS. Trusted host code selects the provider and policy for each Realm. |
| `jidoka_ui` | Jidoka.UI components, programmable definitions, and LiveView rendering |
| `jido_memory` | Memory collections for Agents that declare `Jido.Memory.Plugin` |
| `jido_studio` | Studio routes in development and test only |

Jidoka also pins `jido_browser` for the Browser plugin and its interactive
sessions.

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
Standalone development shows a one-use sign-in link on the page. The same
link is in `/dev/mailbox`.
Hosted installations can enable email links, GitHub, and Google. An embedded
Phoenix app can use its own sign-in and bind its authorized account to the
Jidoka owner. The owner can issue scoped Link credentials from Settings.
[Authentication guide](operations/authentication.md)

## Durable work in an embedded host

Use [Flow operations and human decisions](operations/embedded.md#track-a-flow-operation)
to recover a reply or answer an exact wait. Use
[Agent instances](operations/embedded.md#create-independent-agent-instances)
to give each job its own state and history. In **Admin → Runtime**, select
an instance to see its work state and open the saved Sessions.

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

### Build an Agent from the Operator chat

In Chat, select **Create Agent** or choose an example in the Operator's empty
Chat. Edit the prompt and send it when you are ready. The Operator uses AI to
draft the Agent. In **Agent work**, review the ID, instructions, and model.
Save any edits, then select **Approve Agent** to save revision 1.

The Agent appears once under **Agents** in the Chat sidebar. Select its name
or select **Open chat** on the approved draft to open the main Chat. The
Operator stays at the top of the list. Use **Chats** in the header to start a
separate conversation or return to an earlier one. Each private Chat shows
messages and replies in the same transcript. The Agent receives recent context
and excerpts from some older messages. To bring back an exact detail, find it
with Chat search and paste it into a new message. See
[how private Chat context works](architecture/agent-chat-context.md).

Select **Edit Agent** in the Chat header to change the definition. Select
**Save revision** to save your changes. **Revision history** lists saved
revisions, and **Advanced** opens the JSON editor.

In **Agent work**, select **Run a test** on the approved draft or choose a
saved Agent in **Agent to test**. On a small screen, select **Agent work** to
open the panel. Enter the test input and, if needed, text that the reply must
contain. The test uses the saved revision and a new Session.

If it fails, read the failure details and select **Ask Operator for a fix**.
When a prompt repair needs an earlier decision or exact test result, the
Operator gives a repair Agent access to selected history entries in a new
Session. The Operator gives the reason for the proposal and cites the entries
it used. For a repair that the current Turn can explain, the Operator drafts
the change in that Turn.

Review the proposed change and select **Approve revision**. Select **Run same
input** to test the approved revision with the original input. Run the
suggested regression check to see whether related behavior still works.
The repair is pending verification until these checks pass. Test results stay
in Chat. The saved and live revision labels show which revision is in use.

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
See the [storage operations guide](operations/storage.md) for setup, reset,
backup, restore, and schema checks. See the
[macOS Desktop packaging guide](../rel/app/README.md) to build the desktop app.

## License

Jidoka uses the [Apache License 2.0](https://github.com/agentjido/jidoka/blob/main/LICENSE).
