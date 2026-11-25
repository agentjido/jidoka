---
title: Install Jidoka in a standard Phoenix application
type: implementation-plan
date: 2026-11-25
last_reviewed: 2026-11-25
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Install Jidoka in a standard Phoenix application

## Goal Capsule

Install the `jidoka` Hex package in a fresh Phoenix 1.8 application named
Pickle. Start the Jidoka runtime under `Pickle.Application`. Mount the Jidoka
web surface with one router macro at `/jidoka`. Apply pinned PostgreSQL
migrations from Pickle's normal migration command. Keep the existing Jidoka
Server and Desktop entry points. This request authorizes this plan. The next
executor is the Jidoka maintainer. Local package verification and public Hex
publication have separate completion conditions.

## Product Contract

### Summary

Follow Oban for explicit supervision and versioned migrations. Follow Oban Web
for routes in the host's Phoenix router and self-contained assets. Distribute
the runtime and web surface in one `jidoka` package. [Oban installation](https://oban.hexdocs.pm/installation.html) · [Oban Web installation](https://oban-web.hexdocs.pm/installation.html)

### Problem Frame

The current integration starts `JidokaWeb.Endpoint` even when its listener is
off. It forwards all Jidoka requests to that endpoint and uses `mode` to
select startup and credential behavior. Pickle must be able to use its
generated endpoint and LiveView socket for the full Jidoka installation.

### Actors

- A Phoenix developer installs the package and runs migrations in Pickle.
- The Jidoka owner signs in, completes setup, and uses Chat and the Agent tools.
- Link clients call MCP and A2A or connect with the Link WebSocket protocol.
- A Jidoka maintainer runs local development, tests, Server, Desktop, or
  release maintenance.

### Requirements

- **R1.** A generated Pickle app serves Jidoka from one router declaration.
  `PickleWeb.Endpoint` is the only endpoint in the Pickle deployment. Use
  Pickle's generated LiveView socket and serve Jidoka's packaged assets.
- **R2.** Adding the dependency starts no Jidoka runtime. Pickle starts one
  `Jidoka.Supervisor` explicitly. Remove Jidoka's `mode` setting and its
  startup, credential, and request branches.
- **R3.** Keep Jidoka accounts and permissions. Mount first-run setup, the web
  UI, attachments, and the three Link transports beneath the declared prefix.
- **R4.** Use `Jidoka.Migrator` with pinned `up` and `down` versions. Use a
  separate Jidoka PostgreSQL database and preserve the published version map.
- **R5.** Support standalone Server and Desktop, source development, tests,
  and maintenance with their existing storage and access rules.
- **R6.** Prepare a `jidoka` 1.0 package with Hex-resolvable runtime
  dependencies, prebuilt assets, migrations, and complete Pickle instructions.

### Key Flows

| Use case | Startup and storage |
| --- | --- |
| Pickle with web | The host starts the Jidoka runtime and its own endpoint. Jidoka uses hosted password auth, its own PostgreSQL database, and a persistent data directory. |
| Elixir or Phoenix host with API only | The host adds the same runtime child and omits the router macro. Calls use the public `Jidoka` API. |
| Standalone Server release | Jidoka starts its runtime and its endpoint. Server uses PostgreSQL, hosted password auth, and configured S3 storage. Migrate explicitly before start. |
| Packaged Desktop | The Desktop launcher starts the loopback service with SQLite/Turso, local-device auth, its data lock, Keychain keys, and local SeaweedFS. The launcher migrates before it starts the app. |
| Source development and tests | `mix setup` and `mix phx.server` retain local PostgreSQL and local-device auth. Default tests use SQLite. The Server test target exercises PostgreSQL. |
| Maintenance | Mix or a release command starts the repository as needed and runs the operation. The Jidoka runtime and listeners stay stopped. |

### Acceptance Examples

- A fresh Pickle can add the dependency and start before Jidoka configuration
  is present. It serves its own home page. Jidoka's runtime processes are absent.
- After installation and migration, `/jidoka` opens the first-run flow. The
  owner can register, sign in, complete setup, send a Chat message, open an
  attachment, and sign out. Pickle login survives Jidoka sign-out. The browser
  connects to Pickle's `/live/websocket` and loads the Jidoka asset bundle.
- A Link client uses `/jidoka/link/websocket`, `/jidoka/api/mcp`, and
  `/jidoka/api/a2a` with the existing authentication and message contracts.
- A new Pickle migration can advance the Jidoka schema. Reapplying the same
  operation leaves the same schema. A one-version rollback leaves the previous
  version. A full rollback in a disposable database removes the Jidoka schema.

### Success Criteria

The integration works with the built package in a fresh application. The host
keeps its generated endpoint and asset files. Existing Jidoka entry points pass
their regression checks. The written install instructions reproduce these results.

### Scope Boundaries

The first release supports one Jidoka runtime per BEAM and one mount per router.
The package uses PostgreSQL and Jidoka accounts. Host identity federation,
`Pickle.Repo` reuse, multiple Jidoka instances, and an install generator are
outside this release. The existing Server database can be reused if it has the
current Jidoka migration history. The legacy `jidoka_agents` schema requires
a separate database.

### Key Decisions

Pickle will own HTTP and LiveView. Jidoka will own its processes, credentials,
schema, and router macro. `MIX_TARGET=server` and `MIX_TARGET=desktop` select
Jidoka's standalone build artifacts. Starting the runtime and mounting the web
surface are choices in the consumer's supervision tree and router.

### Rejected Alternatives

The earlier endpoint forward adds an endpoint process to Pickle. A dedicated
embedded Mix target would make a dependency installation depend on the
consumer's build target. Both conflict with the approved Pickle installation.

### Dependencies

Use the repository's Elixir and Phoenix requirements, a working host LiveView
socket, and the PostgreSQL requirements in the installation guide. For the
first release, qualify against the generated Phoenix 1.8 Bandit endpoint.

### Outstanding Questions

The package owner must supply the license and confirm the final version before
public publication. The current candidate version is `1.0.0`. The owner plans
to replace the old `jidoka` Hex API. Record the break in the release notes.

### Sources

The request and follow-ups establish the fresh Pickle test, the Oban pattern,
the endpoint constraint, and removal of `mode`. The repository documents the
current storage and earlier Pickle prototype. [README](../../README.md) · [Current Pickle guide](../operations/embedded.md) · [Storage operations](../operations/storage.md)

## Planning Contract

### Product Contract Preservation

Keep the versioned migration contract, full Jidoka web and Link surfaces, and
the working standalone entry points. Replace the endpoint forward and the
runtime mode from the earlier local prototype. The new Pickle smoke test will
qualify the new design.

### Current System

- `Jidoka.Application` branches on `:mode` and assembles backend children and
  `JidokaWeb.Endpoint`. In embedded mode it validates an endpoint secret, mount
  path, and `server: false`. `Jidoka.Supervisor` is currently a registered name.
  [Application](../../lib/jidoka/application.ex) · [Endpoint](../../lib/jidoka_web/endpoint.ex)
- Web routes and assets use `JidokaWeb.Endpoint` for path generation. The
  endpoint owns both `/live` and `/link`. Ash's browser helpers infer the OTP
  app from the endpoint and the current sign-out call clears the full session.
  [Router](../../lib/jidoka_web/router.ex) · [Web entry point](../../lib/jidoka_web.ex) · [Browser authentication](../../lib/jidoka_link/browser_auth.ex) · [Link socket](../../lib/jidoka_web/link_socket.ex)
- `mode` also changes inference configuration and credential import. The
  dependency defaults to PostgreSQL and hosted auth. The root Mix project
  raises on an unknown target while evaluating its release list.
  [Inference credentials](../../lib/jidoka/inference/credentials.ex) · [Object credentials](../../lib/jidoka/storage/credentials.ex) · [Mix project](../../mix.exs)
- `Jidoka.Migrator` maps versions 1–9 to existing PostgreSQL files. Standalone
  release maintenance uses the same migration directory and Ecto history.
  Desktop adds locking, backup, and restore behavior. [Package migrator](../../lib/jidoka/migrator.ex) · [Release migrator](../../lib/jidoka/release/migrator.ex)

### Target System

The following examples define the proposed Pickle install. First add the
package to Pickle's dependencies and run `mix deps.get` when the version is
available in the package repository.

```elixir
{:jidoka, "~> 1.0"}
```

Use `mix ecto.create` for Pickle's database. Create a separate PostgreSQL
database for Jidoka, for example `pickle_jidoka`. Give the migration role
permission to create `citext` or install the extension before migration.
Set the compile-time Ash default in Pickle's `config/config.exs` if Pickle
has no equivalent setting. Include `password`, `token`, `secret`, and `api_key`
in Pickle's Phoenix `filter_parameters`.

```elixir
config :ash, default_string_length_count: :codepoints
```

Configure a stable Jidoka vault key, a writable absolute data directory, and
the separate database in Pickle's `config/runtime.exs`. Generate the vault key
with `openssl rand -base64 32`. Use distinct values in each environment.

```elixir
config :jidoka, :data_root, System.fetch_env!("JIDOKA_DATA_ROOT")

config :jidoka, Jidoka.Repo.Postgres,
  url: System.fetch_env!("JIDOKA_DATABASE_URL")

config :jidoka, Jidoka.Vault,
  key: Base.decode64!(System.fetch_env!("JIDOKA_VAULT_KEY"))
```

Add the runtime child immediately before `PickleWeb.Endpoint` in
`Pickle.Application`. The rest of the list follows the generated app.

```elixir
children = [
  PickleWeb.Telemetry,
  Pickle.Repo,
  {DNSCluster, query: Application.get_env(:pickle, :dns_cluster_query) || :ignore},
  {Phoenix.PubSub, name: Pickle.PubSub},
  {Jidoka.Supervisor, []},
  PickleWeb.Endpoint
]
```

Import and call this macro in `PickleWeb.Router`, outside an aliased scope
and before any catch-all. The default browser pipeline is `:browser`. The
default LiveView socket path is `/live`.

```elixir
import JidokaWeb.Routes, only: [jidoka_routes: 1]

jidoka_routes "/jidoka"
```

Run `mix ecto.gen.migration install_jidoka`. Put the calls in the generated
module. Pin the version that the installed package ships.

```elixir
defmodule Pickle.Repo.Migrations.InstallJidoka do
  use Ecto.Migration

  def up, do: Jidoka.Migrator.up(version: 9)
  def down, do: Jidoka.Migrator.down(version: 1)
end
```

Run `mix ecto.migrate`, then `mix phx.server` in Pickle. Use Pickle's normal
release migration command in production. Reach `/jidoka/register` through a
trusted network for the first owner registration, then finish setup at
`/jidoka`.

The install migration applies versions 1 through 9. Its rollback removes
versions 9 through 1. When version 10 ships, add a new host migration with
`up(version: 10)` and `down(version: 10)`. That rollback returns to version 9.

### Key Technical Decisions

- **KTD1. One runtime child.** `Jidoka.Supervisor` owns the vault, repository,
  Ash Authentication supervisor, Jidoka PubSub, inference stream tracking,
  Link services, startup checks, Jido, and Chat. Retain ordering and
  `:rest_for_one` where later children depend on earlier ones. Pickle owns its
  endpoint lifecycle and retains its generated supervisor strategy. Jidoka's
  root `config/config.exs` sets the private `:autostart` flag for standalone
  startup. The OTP application starts a separate minimal root
  supervisor by default. The standalone root adds the runtime, standalone
  telemetry and cluster discovery as configured, and `JidokaWeb.Endpoint`.
  Keep `Jidoka.Supervisor` registered only while the runtime is active. Startup
  validates storage and schema before the listener starts. A failed check
  fails startup with its reason. Runtime startup never applies migrations.
  Governs R2 and R5, U1 and U6.
- **KTD2. A shared router macro.** `JidokaWeb.Routes.jidoka_routes/2` defaults
  its options to `[]` and adds the real routes to the caller's router. Use it
  at `/` in the standalone router.
  Browser routes use the host browser pipeline followed by Jidoka's pipeline.
  Use `:browser` and `/live` by default. `browser:` and `socket_path:` can select
  existing host settings. Give browser LiveViews Jidoka root and app layouts,
  unique `live_session` names, and mount-aware paths. Keep dev tools in the
  standalone router. Assets and Link requests have their own route groups.
  Governs R1 and R3, U2–U4. [Oban Web router](https://oban-web.hexdocs.pm/Oban.Web.Router.html) · [Phoenix LiveDashboard router](https://hexdocs.pm/phoenix_live_dashboard/Phoenix.LiveDashboard.Router.html) · [LiveView router](https://hexdocs.pm/phoenix_live_view/Phoenix.LiveView.Router.html#live_session/3)
- **KTD3. Explicit ownership of sessions and credentials.** Scope Jidoka's
  browser keys and assigns inside the host session and load Ash resources with
  `otp_app: :jidoka`. Keep Jidoka's signing key and token validation. Use the
  Jidoka inference client per turn and resolve credentials for each request.
  A Jidoka secret must never overwrite the host's ReqLLM, Jido, or AWS state.
  Keep the current explicit option, provider environment, and stored-key
  precedence. Preserve the standalone S3 fallback and cleanup at standalone
  startup. The shared runtime imports Jidoka's own S3 inputs and preserves host
  AWS environment values. Governs R2, R3, and R5, U3 and U6.
- **KTD4. One PostgreSQL schema history.** Keep the public map append-only.
  Share the PostgreSQL migration execution and legacy-schema check with the
  release command. Retain the release command's result contract and Desktop's
  protection. Keep each host wrapper migration pinned and use a new wrapper
  for each upgrade. Governs R4 and R5, U5.
- **KTD5. One package with bundled output.** Keep `jidoka` as the package.
  Select PostgreSQL and hosted auth by default when Jidoka is a dependency.
  Limit standalone target validation and build-only asset tools to standalone
  builds or package preparation. Qualify with real Hex metadata and dependency
  resolution. Governs R1, R5, and R6, U2 and U7. [Hex build](https://hexdocs.pm/hex/Mix.Tasks.Hex.Build.html)

### System Boundaries and Change Surface

| Surface | Planned contract and compatibility |
| --- | --- |
| OTP | Move runtime composition from `Jidoka.Application` to `Jidoka.Supervisor`. Keep the synchronous readiness gate ahead of dependent workers. Verify restart behavior and rejection of a duplicate runtime. Keep `JIDOKA_RUNTIME_ENABLED` for the existing optional Jido and Chat workers. Check the stopped-runtime guard in Desktop backup and restore. |
| Routes and assets | Derive the mount prefix in the caller's Phoenix scope. Pass it through route data and the signed LiveView session. Resolve paths from `conn` or `socket` and account for any host URL prefix once. Update navigation, redirects, forms, uploads and attachment links. Serve digested assets, fonts, and images from an allowlist under the mount. The Jidoka layout uses the Jidoka digest manifest, LiveSocket client, hooks, and browser preference keys. The host endpoint owns the LiveView socket, session, CSRF token, and LiveView PubSub. Jidoka PubSub carries Jidoka domain events. |
| Browser identity | Keep Ash resource subjects and token storage. Use distinct keys for Jidoka token and return path and a distinct Jidoka user assign. Accept legacy session keys only on the standalone Jidoka endpoint during transition. Renew the host session on Jidoka sign-in while preserving its other keys. Revoke the Jidoka token and delete Jidoka keys on sign-out. Recheck owner and onboarding access on LiveView mount and HTTP requests. Validate return paths within the current mount. |
| Link | Route MCP and A2A outside the HTML pipeline. Build A2A card URLs from the host origin and routed mount prefix. Use a host router upgrade for `/link/websocket` with `WebSockAdapter.upgrade/4`. Share Link frame and event handling with standalone. Preserve the `phoenix` subprotocol, bearer subprotocol token, origin check, 1 MiB frame limit, and close and cleanup behavior. [WebSockAdapter upgrade](https://hexdocs.pm/websock_adapter/WebSockAdapter.html#upgrade/4) |
| Config and secrets | Retain the compile-selected Ash data layer and auth profile. Use Jidoka runtime config for the repo, vault, storage, and inference override. Keep dependency startup free of Jidoka-specific environment and endpoint requirements. Update tests that currently set the global Jido inference client. |
| Data | Keep both Ecto histories, existing migration filenames, credential ciphertext, and Realm and object data layouts. Keep the PostgreSQL migration files and asset outputs in the package. The default embedded file store uses the configured persistent Jidoka directory. |
| Docs | Replace the endpoint-forwarding examples in the Pickle guide. Update the README, boundary and onboarding docs where ownership or paths change. Document upgrade, rollback, secret management, and release preparation. |

### Implementation Units

#### U1. Add the runtime child and boot it from both hosts

- Requirements R2 and R5. Dependencies none.
- Extract the child list from `Jidoka.Application`. Start the runtime before
  the standalone endpoint. Make dependency-only startup inert. Keep temporary
  compatibility for the old wiring until U6 removes its callers.
- Verify with `test/jidoka/application_test.exs`, relevant storage and release
  tests, and a generated Pickle with and without the runtime child. Missing
  schema prevents readiness. A supervised dependency failure restarts the
  children that depend on it. A dependency-only boot leaves the runtime,
  repository, and endpoint registrations absent. Both explicit callers boot.

#### U2. Prove one mounted LiveView on Pickle's socket

- Requirements R1, R3, and R6. Depends on U1 for the Pickle boot fixture.
- Add `JidokaWeb.Routes`, the mount-aware route context, and the Jidoka asset
  routes. Use a small existing Jidoka surface to prove the route, layout, all
  asset classes, and real mount over `/live/websocket` before moving every page.
  Keep `PickleWeb.Endpoint` and Pickle asset source files as generated.
- Verify browser HTTP, static requests, and a connected LiveView at `/jidoka`
  and a second test prefix such as `/ops/agents`. Host navigation and static
  routes still work. Keep browser preference keys for Jidoka and Pickle
  distinct. `Process.whereis(JidokaWeb.Endpoint)` is `nil` in Pickle. A
  successful result permits the full browser and Link cutovers.

#### U3. Move browser auth and the full UI to the shared routes

- Requirements R1 and R3. Depends on U2 for route and session context.
- Move the browser route groups and update all links and redirects in
  controllers, gates, LiveViews, components, and templates. Adapt
  `JidokaLink.BrowserAuth` to use Jidoka identity in the host session, including
  the sign-out handler and LiveView mount. Keep Jidoka account resources in
  Link. Use the shared routes at the standalone root.
- Verify with existing Phoenix authentication and onboarding tests and with
  real Pickle sessions. Use a test-only Pickle identity and return path to
  check session isolation. Test owner registration, setup, sign-in and sign-out,
  revoked session reconnect, CSRF and access checks, Chat streaming, file
  upload and retrieval, and direct links. A Pickle user or return path never
  supplies Jidoka identity or navigation. A standalone session from the prior
  wiring can still sign in and out correctly.

#### U4. Route the Link transports through Pickle

- Requirement R3. Depends on U2 for the route prefix and host context.
- Mount the MCP and A2A Plugs with the correct request handling. Add the raw
  Link WebSocket upgrade. Reuse the Link authentication, grant checks, frame
  dispatch, and subscription lifecycle. Keep standalone clients on the same
  public paths and protocols.
- Run the Link contract and socket tests. Run actual MCP, A2A, and WebSocket
  clients against Pickle. Check card URLs, an authenticated Signal and its
  subscribed event, invalid credentials, origin rejection, an oversized frame,
  and cleanup after disconnect. Existing clients can use the mounted URLs.

#### U5. Qualify versioned PostgreSQL maintenance

- Requirements R4 and R5. Dependencies none.
- Keep the version registry in `Jidoka.Migrator`. Use the same PostgreSQL
  executor for release migration. Preserve Ecto repository startup and cleanup,
  release reporting, and Desktop lock, backup, and restore sequencing.
- Use a disposable PostgreSQL database to prove versions 1–8, advance to 9,
  and roll back to 8 and back to zero. Reapply and simulate a retry after
  Jidoka commits and before the host records the wrapper. Check the version
  ledger, preserved data on the incremental upgrade, and the host's separate
  schema. Reject the legacy schema. Run existing Desktop release tests.

#### U6. Remove `mode` and qualify the runtime composition

- Requirements R2 and R5. Depends on U1 for ownership and U3 and U4 for
  replacement HTTP entry points.
- Remove the old embedded endpoint child, endpoint configuration and forward,
  and all runtime-mode branches. Select inference per turn and pass resolved
  credentials per request. Move standalone S3 environment policy to the
  standalone startup path. Support the existing standalone config reload path.
- Verify that dependency-only, runtime-only, Pickle web, and standalone boots
  use the expected process tree and credential behavior. Test that saved key
  updates change Jidoka's next request without changing Pickle's provider
  config. Test the same guarantee for host AWS variables. `mix precommit`
  passes with no startup or boundary regression.

#### U7. Build and install the Hex candidate

- Requirements R1–R6. Depends on U5 for the migration contract and U6 for
  the final application wiring. Dependency preparation can start during U1–U6.
- Track the twelve Git-pinned packages in `mix.exs`. Select Hex releases with
  the required source behavior. Resolve `zoi` and `jsv` constraint conflicts in
  the owning packages and remove root overrides. Qualify any dependency fixes
  upstream under the owner's authorization. Check advisories and retirements.
  Add the approved license and ship its text. Verify that an unrelated host
  Mix target can evaluate and compile Jidoka as a dependency. Document the
  manual install and mark the break from the old `jidoka` Hex package.
- Build assets and the actual Hex package in a clean tree. Install it in a
  fresh Pickle through an isolated or approved staging Hex repository with
  the real dependency metadata. Repeat the migration and browser scenarios
  from the guide. A path-dependency smoke test is useful earlier. The final
  proof requires a resolved Hex package and its prebuilt output.

### Work Graph

Start U1 and U5. U2 follows U1. U3 and U4 can proceed in either order after U2.
U6 joins U3 and U4. U7 joins U5 and U6. The critical path for the host
integration is U1 → U2 → U3/U4 → U6 → U7. Use a disposable Pickle build and
database for the first proof. The endpoint-free runtime and the full Pickle
web routes meet at U6.

### Verification Contract

| Gate | Units and requirements | Required evidence |
| --- | --- | --- |
| V1. Lifecycle | U1, U6 · R2, R5 | Dependency-only start, runtime-only start, duplicate child, startup failure, worker recovery, and one host endpoint. |
| V2. LiveView and browser isolation | U2, U3 · R1, R3 | Browser joins the generated `/live/websocket`. Jidoka pages use mounted assets and links. Session operations preserve host identity. Host and alternate-prefix routes work. |
| V3. Link clients | U4 · R3 | Successful Link calls over all three transports and preserved authorization, origin, frame, and event behavior. |
| V4. Migrations and recovery | U5 · R4, R5 | Disposable database results at versions 0, 8, and 9, retry evidence, host schema separation, and Desktop maintenance proof. |
| V5. Standalone regression | U6 · R2, R5 | Default `mix precommit`, PostgreSQL suite, normal `mix phx.server`, and isolated Server and Desktop release smoke tests when the executor has authority for release builds. |
| V6. Package and fresh host | U7 · R1–R6 | Local package inventory, Hex-only dependency resolution, and the documented install against a fresh Phoenix app. Repeat V1–V4 against the candidate where applicable. |

Use disposable local PostgreSQL databases and writable data directories.
Run the test gates from the Jidoka root. Review `mix help` for the task options
and use the existing release procedures for build-specific inputs.

```sh
mix precommit
MIX_TARGET=server mix test
```

Build the candidate from a separate clean Jidoka checkout with the default Mix
target and environment. Compile first to generate the colocated LiveView
hooks that the asset build uses.

```sh
mix deps.get
mix compile
mix assets.setup
mix assets.deploy
mix hex.build
```

Use separate clean build directories for the test targets and package build.
In the generated Pickle project run `mix deps.get`, `mix ecto.create`,
`mix ecto.migrate`, and `mix phx.server`. Also apply the host wrapper through
its release migration command. Record the package checksum, resolved
dependency versions, process checks, browser socket and asset results, and
database version transitions.

### Rollout and Recovery

Qualify locally before any public Hex action. Match the candidate archive to
the verified package. The package owner confirms the version, license, and
publication authority. Existing users of the old Hex package can keep their
prior version. The first supported 1.0 install starts with a current or empty
Jidoka database. Deploy the host migration before the new runtime starts.

Back up the separate Jidoka database and keep its matching vault key and file
data before an upgrade. A host migration can be retried if Jidoka commits
before Ecto records the Pickle wrapper. If startup or route checks fail, stop
the rollout. Keep a package that understands the applied migration version.
Use the applicable versioned `down` only after checking data loss and old-code
schema compatibility. For a destructive rollback, restore the matched backup.

### Risks and Assumptions

- The earlier Pickle proof used an endpoint forward. The first risk to retire
  is a real browser joining the host's stock LiveView socket with Jidoka's
  packaged JavaScript. U2 tests this early. U3 tests token and session ownership.
- The generated host listener uses Bandit. The raw WebSocket upgrade must pass
  the existing wire contract through that listener. U4 includes the live
  upgrade and protocol tests.
- Non-Hex dependencies are absent from Hex package dependency metadata.
  A successful `mix hex.build` alone is insufficient. The staged installation
  gates the package. [Hex dependency rules](https://hexdocs.pm/hex/Mix.Tasks.Hex.Build.html#module-dependencies)

### Open Planning Decisions

The runtime and routing work can start. The package owner supplies the license,
confirms the candidate version, and authorizes publication. Suitable upstream
Hex versions and a staged install are release gates in U7. Select exact version
requirements from the compatible releases during implementation.

### Definition of Done

- A fresh Pickle can follow the published install instructions with one runtime
  child, one router declaration, one pinned wrapper migration, and normal host
  configuration. Its generated endpoint and asset pipeline serve as supplied.
- Pickle is the sole HTTP listener and `JidokaWeb.Endpoint` is absent in its VM.
  Jidoka LiveViews, onboarding, attachments, and Link work at the mount.
- The public configuration has no `mode`. Dependency startup, the runtime-only
  host, and standalone startup have the documented process trees.
- Versioned PostgreSQL migration and recovery checks pass. Server, Desktop,
  development, test, and maintenance checks meet V4 and V5.
- The actual Hex candidate passes V6. Docs match the tested steps. Public
  publication requires the package owner's separate approval.

### Planning Sources

See the repository's composition and onboarding rules. The public Oban Web
docs establish the host-facing contract. The open Phoenix LiveDashboard router
provides the implementation reference for host route registration, layouts,
asset routes, and the host LiveView socket. [Module boundaries](../architecture/module-boundaries.md) · [Onboarding](../architecture/onboarding.md) · [LiveDashboard router source](https://github.com/phoenixframework/phoenix_live_dashboard/blob/v0.8.7/lib/phoenix/live_dashboard/router.ex) · [Phoenix endpoint template](https://raw.githubusercontent.com/phoenixframework/phoenix/v1.8.15/installer/templates/phx_web/endpoint.ex.eex)

## Adapter Results

- Markdown is the canonical implementation plan in this file.
- Optional HTML and Beadwork outputs were outside the request.
