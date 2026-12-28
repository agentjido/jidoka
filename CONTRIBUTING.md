# Contribute to Jidoka

Use Elixir 1.19 or later. CI tests Elixir 1.19 on OTP 28 and Elixir 1.20 on
OTP 29. Start PostgreSQL and follow the [local setup](https://github.com/agentjido/jidoka/blob/main/docs/jidoka-1.0-preview.md#local-development).
The default test suite uses SQLite.

Beadwork (`bw`) is required for tracking contributions. Follow the setup and
work commands in `AGENTS.md`.

Run these checks before opening a pull request.

```sh
mix precommit
mix quality
mix coveralls
mix docs -f html --warnings-as-errors
```

`mix quality` checks formatting, compiler warnings, Credo, Dialyzer, and
public documentation. `mix coveralls` checks the 80% line coverage floor.
Use Conventional Commits for commits and pull request titles, for example
`fix(chat): preserve the current room`. GitOps writes release entries in
`CHANGELOG.md`. Install the optional commit message hook with
`mix install_hooks` from the primary checkout.

## Unit coverage

Tag a test with `:unit` if it exercises behavior without starting Jidoka,
opening a database, starting the runtime, making a network request, or
mounting an authenticated LiveView. Stub external dependencies as needed.
Use `@moduletag :unit` only when this rule applies to the full module.

```sh
MIX_ENV=test mix coveralls.json --no-start --only unit --output-dir cover/unit \
  test/jidoka test/jidoka_admin test/jidoka_link test/jidoka_web
MIX_ENV=test mix run --no-start scripts/unit_coverage.exs cover/unit/excoveralls.json
```

The report counts executable lines in each production namespace. The
default suite also runs the integration tests. Run [load tests](test/load/README.md)
with their separate command.

## Prepare a Hex release

Complete the open release gates in the
[Phoenix integration plan](https://github.com/agentjido/jidoka/blob/main/docs/plans/2026-11-25-0900-jidoka-hex-integration-plan.md).
Qualify the built package in a fresh Phoenix host with the
[installation guide](docs/operations/embedded.md). Confirm the release version
with the package owner. Jidoka uses the
[Apache-2.0 license](https://github.com/agentjido/jidoka/blob/main/LICENSE).

Run **Release** in GitHub Actions with `dry_run` enabled. After the checks
pass, run **Release** with `operation: prepare` and `dry_run` disabled. For
the first release, confirm that the approved version matches `mix.exs`
and the initial changelog entry. The shared workflow tags that commit.
For later releases, GitOps updates the changelog and version before the
workflow pushes the release commit and tag. The prepare job uses
`GITHUB_TOKEN` to start the publish job. A manual `v*` tag push can also
start publication. The publish job requires `HEX_API_KEY`.

## Exceptions to the Jido package standards

Jidoka keeps `Jidoka`, `JidokaLink`, and the documented Phoenix integration
as its public interfaces. The package uses Jido and Ash validation where
those APIs own the schema. A package-wide Splode migration and an Igniter
installer require separate changes. The manual installation guide covers
the host's database, migrations, and identity wiring.

The current dependency graph requires Elixir 1.19. Add an experimental CI
lane when an exact release candidate for the next Elixir line is available.
CI uses the higher-priority Credo checks during adoption. It keeps the
Phoenix formatter settings so existing HEEx templates retain their format.
CI permits the first versioned changelog and checks for new Unreleased
sections. Restore the shared changelog guard after the initial import.

The shared CI Hex check is deferred while the runtime dependencies still
use Git pins. As of 2026-11-28, Hex has no packages for `jido_connect`,
`jido_harness`, `jido_realm`, `jido_shell`, or
`jido_workspace`. The current dependency constraints also require overrides
for `jsv` and `zoi`. Use compatible Hex releases and remove the overrides
before enabling the shared CI Hex check.

Jidoka pins `jidoka_ui` by Git revision for components and programmable UI.
Use `Jidoka.UI` for both. The `v0.6.0` tag predates the combined API.

The release preflight checks dependency advisories and retirements, builds
the Phoenix assets, and runs `mix hex.build`.
See the [Jido package standards](https://jido.run/docs/contributors/package-quality-standards).
