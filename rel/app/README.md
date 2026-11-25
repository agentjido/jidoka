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
2. Downloads the pinned SeaweedFS binary and verifies its SHA-256 digest.
3. Builds the Desktop Mix release with AshSqlite, Turso, and its BEAM runtime.
4. Includes SeaweedFS and the precompiled Sediment NIF in `Jidoka.app`.
5. Stops the installed menu bar app if it is open.
6. Replaces `~/Applications/Jidoka.app` and opens it.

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

## Publish a signed Desktop update

Use one Apple Developer ID Application identity and Team ID across releases.
Build on a Mac for each architecture you plan to support. Set the Mix, Cargo,
and Tauri versions to the stable release tag without the `v`.

Set the public release repository during packaging so Finder launches the app
with the correct update feed. Use a public GitHub release repository that
users can access without credentials. Give `notarytool` a Keychain profile
with access to the approved Apple team.

```sh
JIDOKA_UPGRADE_REPOSITORY=owner/desktop-releases \
JIDOKA_CODESIGN_IDENTITY="Developer ID Application: Example (TEAMID)" \
JIDOKA_NOTARY_PROFILE=jidoka-notary \
  rel/app/jidoka.sh package v0.1.0
```

The command builds the app, checks the version and architecture of the
package, signs it, and submits the disk image for Apple notarization. It
writes the verified disk image to the Tauri bundle's `dmg` directory as
`Jidoka-<version>-macos-<arch>.dmg`.

Use the same tag in the release repository. Create a GitHub release draft
with `gh release create --draft --verify-tag` and attach the verified disk
images for all supported architectures. Verify the draft assets against the
files from each runner before you publish it as the latest stable release.
[Apple distribution](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) · [GitHub releases](https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository)

The app checks for a newer stable release after it starts and about once per
day. It gives the release 24 hours before it shows an update notice in Chat.
Use **Updates…** in the tray to open Settings. There you can turn off
automatic checks or check once. The release link opens in the browser. Quit
Jidoka before you replace the app bundle. Leave the data directory in place.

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
- SeaweedFS S3 and encryption keys: macOS login Keychain
- Lumis compiled-module cache: `~/.jido/cache/lumis`
- SeaweedFS data: `~/.jido/stores/seaweedfs`
- Log: `~/Library/Logs/Jidoka.log`
- Web UI: `http://127.0.0.1:32124`

Desktop development and tests use the same Turso engine without encryption.
The production Desktop app uses experimental AEGIS-256 encryption. Turso runs
in the BEAM process through the released Sediment NIF. There is no separate
database process or local database HTTP listener. The hosted Server target
continues to use PostgreSQL.

The Tauri process is the Desktop service supervisor. It starts the bundled
SeaweedFS process on loopback, waits for its S3 port, and then starts Jidoka.
Stop, Restart, and Quit apply to both processes. If SeaweedFS stops, Tauri also
stops Jidoka and reports a failed service.

SeaweedFS stores object bytes under `~/.jido/stores/seaweedfs`. Its SSE-S3 key
stays in the macOS login Keychain. Tauri passes the local S3 client credential
to Jidoka only for startup. Jidoka imports that credential into its encrypted
vault, removes it from the process environment, creates the `jidoka` bucket,
and verifies AES-256 default bucket encryption before the web endpoint starts.

The build pins SeaweedFS 4.51. Set `SEAWEEDFS_BINARY` to an executable to test
another local build. The build copies that executable into the app bundle.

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
