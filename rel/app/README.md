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
2. Builds the Desktop Mix release with SQLite and its BEAM runtime.
3. Builds `Jidoka.app`.
4. Stops the installed menu bar app if it is open.
5. Replaces `~/Applications/Jidoka.app` and opens it.

Use another install directory when necessary:

```sh
JIDOKA_INSTALL_DIR=/Applications rel/app/jidoka.sh push
```

The `/Applications` directory can require administrator access. The script
does not request administrator access.

## Other commands

```sh
# Build the app without installation.
rel/app/jidoka.sh build

# Build and open the app from the Tauri build directory.
rel/app/jidoka.sh app

# Run the menu shell against the development Phoenix server.
rel/app/jidoka.sh dev
```

The installed app uses these paths:

- App: `~/Applications/Jidoka.app`
- Data: `~/.jido`
- Credential vault key: macOS login Keychain
- Lumis compiled-module cache: `~/.jido/cache/lumis`
- Log: `~/Library/Logs/Jidoka.log`
- Web UI: `http://127.0.0.1:32124`

Use **Settings…** in the menu bar to add model-provider keys. Jidoka encrypts
the keys in SQLite with AshCloak. The separate vault key is generated on first
start and stays in the macOS login Keychain. The `push` command preserves the
database and does not replace the Keychain entry. On macOS, Jidoka does not
read or import the old file-based vault key.

Set `JIDOKA_DESKTOP_PORT` before a development build to use a different port.
Finder does not load shell environment variables when it starts an installed
app, so packaged installs use port `32124`.
