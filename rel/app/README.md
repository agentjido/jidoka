# Jidoka for macOS

The macOS app is a small Tauri menu bar process. It starts the packaged
`jidoka_desktop` Mix release as a child process. The Mix release contains ERTS,
so the installed app does not need Erlang or Elixir from the development
machine.

## Local development install

Run this command from any directory:

```sh
rel/app/jidoka.sh push
```

The command does these tasks:

1. Builds the Phoenix assets.
2. Builds the Desktop Mix release with AshSqlite, Turso, and its BEAM runtime.
3. Includes the precompiled Apple Silicon Sediment NIF in `Jidoka.app`.
4. Stops the installed menu bar app if it is open.
5. Replaces `~/Applications/Jidoka.app` and opens it.

Use another install directory when necessary:

```sh
JIDOKA_INSTALL_DIR=/Applications rel/app/jidoka.sh push
```

The `/Applications` directory can require administrator access. The script
does not request administrator access.

Production builds must use one stable macOS signing identity. This keeps
Keychain access stable across app updates:

```sh
JIDOKA_CODESIGN_IDENTITY="Developer ID Application: Example (TEAMID)" \
  rel/app/jidoka.sh build
```

Without this variable, the build uses an ad-hoc signature for local testing.
macOS can ask for Keychain approval again after an ad-hoc rebuild.

## Other commands

```sh
# Build the app without installation.
rel/app/jidoka.sh build

# Build and open the app from the Tauri build directory.
rel/app/jidoka.sh app

# Run the menu shell with an unencrypted, in-process Turso database.
rel/app/jidoka.sh dev
```

The installed app uses these paths:

- App: `~/Applications/Jidoka.app`
- Data: `~/.jido`
- Credential vault key: macOS login Keychain
- Database encryption key: macOS login Keychain
- Lumis compiled-module cache: `~/.jido/cache/lumis`
- Log: `~/Library/Logs/Jidoka.log`
- Web UI: `http://127.0.0.1:32124`

Desktop development and tests use the same Turso engine without encryption.
The production Desktop app uses experimental AEGIS-256 encryption. Turso runs
in the BEAM process through the released Sediment NIF. There is no separate
database process or local database HTTP listener. The hosted Server target
continues to use PostgreSQL.

Use **Settings…** in the menu bar to add model-provider keys. Jidoka encrypts
the keys with AshCloak. The separate vault key is generated on first start and
stays in the macOS login Keychain. A second Keychain key protects the complete
Desktop database with Turso's experimental AEGIS-256 encryption. The `push`
command does not replace either Keychain entry.

This experimental path does not convert an existing plain SQLite database.
The Desktop launcher detects that file and stops without changing it. Move the
plain database to a safe location before you test a new encrypted database.

Set `JIDOKA_DESKTOP_PORT` before a development build to use a different port.
Finder does not load shell environment variables when it starts an installed
app, so packaged installs use port `32124`.
