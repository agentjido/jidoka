---
title: Signed Desktop releases for Jidoka
type: implementation-plan
date: 2026-11-28
last_reviewed: 2026-11-28
status: proposed
---

# Signed Desktop releases for Jidoka

Publish a signed macOS disk image and a signed Windows installer for each
supported architecture on GitHub Releases. Keep the macOS source install
available for local development. Keep the Phoenix library and standalone
Server as separate install paths with their existing quality checks.

## What Livebook does

Livebook assembles an Elixir release on each native runner and bundles it
with the Tauri app. Its workflow creates a draft GitHub release for a stable
tag, builds for Apple silicon, Intel Mac, and Windows x64, and uploads the
installers to the draft. Its macOS job imports the Apple certificate into a
runner Keychain and checks Gatekeeper after bundling. Its Windows bundle
uses an Azure-backed signing command and NSIS to produce a setup executable.
The workflow also has Linux, nightly, and Tauri updater jobs and settings.
The `v0.19.11` release contains two `.dmg` files and one Windows `.exe`.
[Release workflow](https://github.com/livebook-dev/livebook/blob/a1cef4e603f71bcd2493928fc52630cabd818cc7/.github/workflows/release.yml) ·
[Build wrapper](https://github.com/livebook-dev/livebook/blob/a1cef4e603f71bcd2493928fc52630cabd818cc7/rel/app/tauri.sh) ·
[Tauri configuration](https://github.com/livebook-dev/livebook/blob/a1cef4e603f71bcd2493928fc52630cabd818cc7/rel/app/src-tauri/tauri.conf.json) ·
[Published release](https://github.com/livebook-dev/livebook/releases/tag/v0.19.11)

Use the native build matrix and the draft release pattern. Use Jidoka's
existing macOS packager and release notification. This plan covers manual
updates from GitHub Releases. Linux, nightly builds, and in-app installation
are outside the release scope.

## Current release paths

- **Library.** A Phoenix host adds the Jidoka runtime and routes and keeps
  its endpoint and sign-in. The 1.0 Hex release still needs published
  dependencies. [Phoenix integration](../operations/embedded.md)
- **Server.** A standalone Mix release uses PostgreSQL and an S3-compatible
  object store. [Storage operations](../operations/storage.md)
- **Desktop.** `jidoka.sh` builds a macOS app with its BEAM runtime, Sediment
  NIF, and SeaweedFS. `package` already checks versions and architectures,
  signs nested executables, builds the disk image, submits it to Apple,
  staples the ticket, and checks Gatekeeper. Windows needs a native launcher.
  [macOS developer guide](../../rel/app/README.md) ·
  [Package script](../../rel/app/distribution.sh)

## Local macOS evidence

On Apple silicon, `jidoka.sh build` produced a valid ad-hoc signed app.
The app, BEAM, Sediment NIF, and SeaweedFS all passed the arm64 check.
`jidoka.sh push` copied the app to a temporary install directory and
requested launch. With temporary keys, the installed launcher migrated an
encrypted Turso database and served the first-run page with the bundled
SeaweedFS. The shell distribution tests passed. The tray's launch and
Keychain access still need a clean-machine check with a Developer ID build.

## Tasks and checks

The release owner accepts the signed downloads and controls publication.
An implementation assignee can start the native build work with no signing
credentials. The release owner supplies access through GitHub environments
before a signing job runs.

| Task | Depends on | Result and acceptance check |
| --- | --- | --- |
| T1. Build macOS apps without signing secrets | None | Pin the Erlang, Elixir, Rust, and Tauri tools on `macos-15` and `macos-15-intel`. Run the shell tests and `jidoka.sh build` on a clean runner. Check the app, BEAM, Sediment, and SeaweedFS architectures. A fresh app starts with a temporary data directory. |
| T2. Prove the Windows runtime | None | On `windows-2022` or a qualified x64 successor, build the Desktop Mix release with native Windows tools. Start it against bundled SeaweedFS, migrate a fresh encrypted database, and serve the first-run screen. Fail the job if a required native dependency cannot compile or load. |
| T3. Build the Windows installer | T2 | Bundle the Windows release as a per-user NSIS installer. A clean Windows x64 VM installs, starts, stops, restarts, upgrades, and uninstalls it. Update the release feed to match Windows x64 assets before this target ships. |
| T4. Sign and qualify installers | T1 for macOS. T3 for Windows. | Each signing job uploads a signed installer and its SHA-256 digest. macOS passes `codesign`, `stapler validate`, and Gatekeeper. Windows passes Authenticode and timestamp verification for Jidoka's executables and installer. Each signed installer passes a clean-machine launch and an upgrade with existing data. |
| T5. Publish an approved GitHub release | T4 for every advertised architecture | Attach the whole verified set to a draft for the approved tag. Download the draft assets and compare hashes. Publish only after the release owner approves. The desktop notification selects the matching installer from the public release after its 24-hour delay. |

GitHub currently lists native runners for both macOS architectures and
Windows x64. A Mix release includes native code for its target system. Build
each target on its own OS and architecture. [GitHub runner labels](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) ·
[Mix release requirements](https://mix.hexdocs.pm/Mix.Tasks.Release.html)

### T1 and T4 on macOS

Run the build with no signing secrets in the build-check job. On the signed
job, import a Developer ID Application certificate into a temporary Keychain
and create the `notarytool` profile on that runner. Use the same Apple team
and application identity for each release so an upgrade can read the same
Keychain entries. Set `JIDOKA_UPGRADE_REPOSITORY` to the approved public
release repository. Clean up the Keychain and certificate files on success
or failure. Preserve the status and redacted notarization log if Apple rejects
the job. A rejected job produces no release asset. [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

Use `Jidoka-<version>-macos-arm64.dmg` and
`Jidoka-<version>-macos-x86_64.dmg`. The package script checks that the tag,
Mix release, Cargo package, and Tauri bundle have the same version. The
macOS workflow checks the tag version before it builds. The Mix, Cargo, and
Tauri versions and the Cargo lockfile now match at `1.0.0`. Before enabling
automatic Desktop release preparation, include those files in its version
update and validation. [macOS workflow](../../.github/workflows/desktop-macos.yml)

### T2 through T4 on Windows

1. Confirm that the pinned dependency graph builds on Windows x64. The
   pinned Sediment package lists an x64 Windows NIF. Confirm it loads and
   opens an encrypted database. `jido_realm` pulls in `erlexec`, whose
   documented platforms exclude Windows. `jido_harness` also builds
   vendored native code. Prove this graph before writing installer code.
   If it fails, port or replace those dependencies with an approved
   Windows implementation before treating Windows as supported.
2. Bundle the Windows BEAM release and `weed.exe` from the pinned SeaweedFS
   `windows_amd64.zip` asset. Verify the archive digest. Add a native Windows
   launcher for migration, process supervision, and opening the loopback UI.
   Use a Windows job object to manage the BEAM and SeaweedFS process trees.
   The current Rust code and `bin/desktop` launcher depend on Unix process
   groups, signals, and `sh`. [SeaweedFS 4.51](https://github.com/seaweedfs/seaweedfs/releases/tag/4.51)
3. Choose a per-user data directory and use a Windows credential store for
   the vault, database, and object-store keys. Test process cleanup, data
   locking, encryption, and key access after an upgrade. Check WebView2 and
   Visual C++ runtime prerequisites on a clean Windows system.
4. Package `Jidoka-<version>-windows-x64-setup.exe`. Use a public-trust
   Authenticode signer with a timestamp. The proposed signer is Microsoft
   Artifact Signing with GitHub OIDC and a role scoped to the certificate
   profile. Sign binaries before packaging, sign the final installer, and
   check the signing chain with `signtool verify /pa /v`. Keep third-party
   signatures intact where applicable. [Tauri NSIS installer](https://v2.tauri.app/distribute/windows-installer/) ·
   [Artifact Signing with OIDC](https://github.com/Azure/artifact-signing-action/blob/main/docs/OIDC.md) ·
   [SignTool](https://learn.microsoft.com/en-us/windows/win32/seccrypto/signtool)

### T5 release coordination

Start a separate Desktop release workflow with manual dispatch from the
protected default branch. Require an existing stable tag that points to an
approved commit. Resolve the tag to a commit SHA once and use that SHA for
all builds. Use the same tag for all installer names. Use concurrency per
tag so only one run can write the draft. Give only the draft and publication
job GitHub release write access. Give only the Windows signing job Azure
OIDC access. Keep signing credentials away from pull-request runs.

The existing shared Hex publisher can create a public GitHub release by
itself after it publishes to Hex. For a joint release, make the Desktop
workflow create the draft first and verify that the Hex workflow updates
its notes without publishing the draft. Gate the Hex publish step on that
draft when both products ship from the same tag. The Desktop workflow
publishes the draft after the complete installer set passes. A repeat run
may finish a draft with matching hashes. If the tag already has a public
release or a conflicting asset, stop and report the conflict.
[Jidoka Hex workflow](../../.github/workflows/release.yml) ·
[Shared Hex publisher](https://github.com/agentjido/github-actions/blob/v5/.github/workflows/jido-release.yml)

Test a missing installer, a wrong architecture, a failed signature, and a
repeat run before the first public release. Keep the last good public
release available when a candidate fails. The current checker reads only
GitHub's latest stable release and looks for a macOS asset. Once signed
Desktop downloads ship, test that a library-only release does not hide an
eligible Desktop update. Use the newest eligible Desktop release if the
latest stable tag lacks a matching installer. [Release feed](../../lib/jidoka/system/release_feed.ex)

## Release owner decisions

- Confirm `agentjido/jidoka` as the public download repository and approve
  the initial architecture list. The proposed list is Apple silicon, Intel
  Mac, and Windows x64. macOS can qualify first while Windows work proceeds.
- Confirm the Apple team and Developer ID identity. Confirm an eligible
  Microsoft public-trust signing account or an existing approved equivalent.
- Confirm the first tag and whether the first Desktop release ships with
  Hex 1.0 or on its own. Keep Hex release checks enabled in both cases.
