---
title: Upgrade notifications for signed Jidoka releases
type: implementation-plan
date: 2026-11-25
last_reviewed: 2026-11-25
artifact_contract: kata-plan/v1
artifact_readiness: planning-blocked
domain: software
execution: code
product_contract_source: direct-request
---

# Upgrade notifications for signed Jidoka releases

## Goal Capsule

Tell the Jidoka owner when a newer stable release is available and give them a
link to its signed installer on GitHub. Use Livebook's background check and
in-app banner. The proposal starts with packaged macOS Desktop and manual
installation. The application and UI work can start with fixtures. The
release owner must confirm the GitHub destination and signing identity before
release qualification. The current request authorizes research and this plan.

## Product Contract

### Summary and problem

The owner needs to learn that an upgrade is available during normal use and
find the correct release. The release owner publishes signed upgrades to GitHub.

### Actors and requirements

- R1. Tell the Jidoka owner when a newer stable release is available. Follow
  Livebook's update notification pattern.
- R2. Take the owner to the corresponding GitHub release. Publish signed
  installers for the platforms that the release supports.
- R3. Let the owner control automatic checks. Background checks must let
  the owner start Jidoka and use Chat when GitHub is unavailable.

### Key flows and acceptance examples

- A packaged Desktop on `1.2.0` detects an eligible `v1.3.0` GitHub release
  with an installer for its CPU architecture. The Chat banner shows
  `Jidoka 1.3.0 is available` and **View release** opens that release page.
- Settings shows the installed version and the result of the last check.
  The automatic-check setting survives an app restart. The owner can request
  one check from Settings while automatic checks are off.
- The release owner verifies the final installer and its app bundle before
  the GitHub release can become visible to the checker. An owner can quit the
  old app, replace it, and open the new app with the same data and credentials.

### Success and proposed scope

The owner can find the correct release in Chat or Settings. A release that is
still a draft, a prerelease, too recent, equal, older, or missing an applicable
installer gives no banner. The first delivery covers packaged macOS Desktop
on the architectures that the release owner supports. Hosted notifications,
native install prompts, and in-app installation are future scope decisions.

### Key decisions, dependencies, and outstanding questions

GitHub Releases and signed distribution are requirements from the request.
The first delivery uses a non-modal banner and a browser link. It depends on
an approved GitHub release destination and a production signing identity. See
the open planning decisions for the release owner.

### Sources

The request on 2026-11-25 specifies the Livebook pattern, GitHub publication,
and signed releases. The repository supports a packaged macOS app and has a
single owner who reaches Chat after setup. [Jidoka README](../../README.md) · [Desktop packaging](../../rel/app/README.md)

## Planning Contract

### Product Contract Preservation

The plan retains the requested notification, GitHub distribution, and signed
releases. Desktop first and manual installation are proposals for the first delivery.

### Current System

**Livebook web.** Livebook v0.19.11 starts a supervised `UpdateCheck` process.
It uses Req to get GitHub's latest release in a separate task. It checks on
startup, then after 24 hours on success or one hour on failure. It checks the
tag with Elixir `Version`, requires a stable release, and waits until more than
24 hours after publication. Home reads the cached version at mount and shows
a banner with a link to the update instructions. A system setting enables
checks by default and lets the user turn them off. [Supervisor](https://raw.githubusercontent.com/livebook-dev/livebook/v0.19.11/lib/livebook/application.ex) · [Update checker](https://raw.githubusercontent.com/livebook-dev/livebook/v0.19.11/lib/livebook/update_check.ex) · [Home banner](https://raw.githubusercontent.com/livebook-dev/livebook/v0.19.11/lib/livebook_web/live/home_live.ex) · [Settings screen](https://raw.githubusercontent.com/livebook-dev/livebook/v0.19.11/lib/livebook_web/live/settings_live.ex) · [Settings storage](https://raw.githubusercontent.com/livebook-dev/livebook/v0.19.11/lib/livebook/settings.ex)

**Livebook Desktop.** The public main branch has a separate Tauri v2 updater.
It checks at startup and from **Check for Updates…** in the tray. It prompts
before download and installation, then restarts after success. Tauri uses a
bundled public key and reads `latest.json` from GitHub Releases. The release
workflow supplies distinct credentials for Apple signing and updater signing.
The v0.19.11 release has the manifest, macOS disk images, and updater archives
with detached signatures. The 24-hour delay belongs to the web checker.
[Desktop updater](https://raw.githubusercontent.com/livebook-dev/livebook/main/rel/app/src-tauri/src/lib.rs) · [Updater configuration](https://raw.githubusercontent.com/livebook-dev/livebook/main/rel/app/src-tauri/tauri.conf.json) · [Release workflow](https://raw.githubusercontent.com/livebook-dev/livebook/main/.github/workflows/release.yml) · [v0.19.11 assets](https://github.com/livebook-dev/livebook/releases/expanded_assets/v0.19.11)

**Jidoka.** Tauri starts SeaweedFS and the packaged BEAM app, then opens
Phoenix in the browser. The build script makes an `.app`, signs it after the
Tauri build, and supports ad-hoc signing for local builds. The checkout has no
GitHub release workflow. Mix, Cargo, and Tauri config each specify `0.1.0`.
The build selects SeaweedFS for the build host's CPU architecture. Chat and
Settings are protected LiveViews. `Jidoka.Settings` already stores system
settings. `Jidoka.System` has local operations through JidokaLink.
[Desktop build](../../rel/app/jidoka.sh) · [Tray](../../rel/app/src-tauri/src/lib.rs) · [Mix](../../mix.exs) · [Cargo](../../rel/app/src-tauri/Cargo.toml) · [Tauri](../../rel/app/src-tauri/tauri.conf.json) · [Routes](../../lib/jidoka_web/router.ex) · [Settings](../../lib/jidoka/settings.ex) · [System operations](../../lib/jidoka_link/operations/system.ex)

### Target System

On packaged Desktop, one supervised worker checks the configured GitHub
release repository. Chat and Settings read the cached result through
JidokaLink. Settings controls checks. The tray's **Updates…** item opens
Settings through the existing browser path when the service is ready.
**View release** opens the GitHub tag page. The user quits, downloads the
signed disk image for their Mac, replaces the app, and opens Jidoka.

### Key Technical Decisions

- **KTD1. Check one stable release feed.** Use Req to call the configured
  repository's `/releases/latest` endpoint. Use the installed OTP application
  version for comparison. Require a valid `v<SemVer>` tag, `draft: false`,
  `prerelease: false`, a valid publication time at least 24 hours old, and
  the expected uploaded disk image for the packaged CPU architecture. Use
  `Jidoka-<version>-macos-<arch>.dmg` with `arm64` or `x86_64` for supported
  architectures. If the latest release is ineligible, show no notification
  for that release.
  Start with a public release feed and requests without credentials. Build
  the release link from the configured repository and the validated tag on
  `https://github.com`. Restrict metadata requests to `https://api.github.com`
  and bound the response size. Treat all other metadata as untrusted text.
  R1–R3, U1. [GitHub Releases API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)
- **KTD2. Put check state in the application.** `Jidoka.System` owns the
  checker and one boolean system setting through `Jidoka.Settings`. A
  supervised task makes each request with a bounded timeout. Run one check at
  a time. Start at launch and repeat after 24 hours on success or one hour on
  a transient failure. Honor a later GitHub rate limit deadline and use the
  response ETag where present. A `304` reuses the cached release metadata and
  reevaluates age and eligibility with the current clock. R1 and R3, U1.
  [GitHub request guidance](https://docs.github.com/en/rest/using-the-rest-api/best-practices-for-using-the-rest-api)
- **KTD3. Use one notification surface and one control surface.** Chat shows
  a banner when an eligible update exists and automatic checks are on.
  Settings shows the installed version, an automatic-check switch, a manual
  check button, and the result. The tray opens Settings. Local Link operations
  carry the read, switch, and check calls through `Jidoka`. Use a local PubSub
  change event so an open page can read the new cached status. R1–R3, U2.
  [Module boundaries](../architecture/module-boundaries.md)
- **KTD4. Verify the final bytes before publication.** Use one release
  version across the tag, Mix release, Cargo package, and Tauri bundle.
  Sign the app and disk image with the approved Apple Developer ID, notarize
  and staple the distribution, then verify the exact artifacts to upload.
  Keep `dev.jido.Jidoka` and the installed app's Keychain access working.
  Prepare all resources before signing. Verify valid signatures for the
  bundled executables and use hardened runtime and secure timestamps where
  Apple requires them. R2, U3–U4.
  [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

### System Boundaries and Change Surface

| Surface | Planned change | Rule |
| --- | --- | --- |
| OTP and outbound HTTP | Add a System child after the endpoint in the `:rest_for_one` tree. Use an isolated task and small in-memory status. | Enable requests only in an explicitly configured production Desktop build. An absent worker or endpoint yields `unavailable`. No check belongs in the startup gate. |
| Settings and data | Store a system boolean such as `updates.automatic_checks` with a default of `true` on configured Desktop when the key is absent. | Skip automatic requests on a settings read error. A failed write leaves the prior choice in effect. The worker owns the timer, ETag, status, and last successful check time in memory. |
| Web and Link | Add local operations under System. Chat and Settings subscribe before reading initial status on connected mount and reread on change. | Check the existing authenticated owner scope for mutations. Keep operations local to the browser surface. Show the release link only from validated metadata. |
| Desktop and packaging | Open the Updates section in Settings from the tray. Build a versioned disk image per supported architecture with the correct BEAM, NIF, and SeaweedFS binaries. | Keep the distribution trust check in release qualification and macOS. The notice is a release availability claim. |

The cached status includes the installed version and applicable timestamps.
Report `disabled` when scheduled checks are off and there is no manual result,
`checking` while a request runs, `current` when the installed version is at
least as new as the stable release, `pending` while a newer release is inside
the 24-hour wait, and `available` with a version and link when all checks pass.
Use `unavailable` for request failures, invalid metadata, and newer releases
that lack a matching installer. Show a manual result in Settings when
automatic checks are off. Turning automatic checks off cancels the timer,
hides the banner, and discards a late automatic result. Re-enabling starts a
fresh check. Reuse any in-flight request for a manual check. Apply a cooldown
of one minute after completion. Rate-limit deadlines apply to both triggers.

During a transient failure, Settings reports `unavailable`. Chat can still
show the last eligible release for up to 48 hours from its last successful
validation. Send a change event when that period ends so open Chat pages
clear the banner. Clear it immediately if a valid response reports an
ineligible release or the release endpoint returns `404`. On `404`, discard
the cached metadata and ETag and check again at the normal daily interval.
Retry transient failures with the hourly schedule. Report only a bounded
failure category in logs. The release feed receives no account data or
GitHub credential. The check reads metadata.

### Implementation Units

#### U1. Detect an eligible release

Implement the worker under `Jidoka.System`. Wire it under
`Jidoka.Application` and add the System status and settings operations to
`Jidoka`. Use fixture configuration for the repo and asset naming contract,
plus an injected clock and Req test adapter. Complete when a cached status
read returns promptly while a check is in progress and all version, asset,
failure, and scheduling cases in the verification table pass. R1–R3, KTD1–KTD2.
[Application supervision](../../lib/jidoka/application.ex) · [Public API](../../lib/jidoka.ex)

#### U2. Show the notice and let the owner control checks

After U1, add local operations to `JidokaLink.Operations.System`.
Put the banner in the main Chat column and an Updates section in Settings.
Supply stable element IDs, keyboard-accessible controls, and a status region
for manual-check results. Show the last known installed version when the feed
is unreachable. Use the tray's current Settings route and ready-state control.
Complete when an open Chat updates from a worker event and the owner can
control checks from Settings. R1–R3, KTD3.
[Link operations](../../lib/jidoka_link/operations/system.ex) · [Chat template](../../lib/jidoka_web/live/chat_live.html.heex) · [Settings template](../../lib/jidoka_web/live/settings_live.html.heex) · [Tray](../../rel/app/src-tauri/src/lib.rs)

#### U3. Qualify the signed release artifacts

Prepare the production build path from `rel/app/jidoka.sh`. Fail a production
build if it uses an ad-hoc signature, if version or architecture values disagree,
or if signing or notarization fails. Build for each supported architecture on a
matching runner unless all packaged components are verified for cross-builds.
Use a GitHub release draft, attach every qualified asset, and check the asset
inventory, tag, and signing evidence before publication. Keep signing secrets
in the protected release environment. Complete when the qualified bytes and
their signature and notarization evidence are ready for GitHub. R2, KTD4.
[Desktop build](../../rel/app/jidoka.sh) · [GitHub release management](https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository)

#### U4. Prove the release and notification together

After U2 and U3, qualify two signed builds in an authorized test release
repository and with isolated Desktop data. Check that the old app shows the
notice for the new release and opens the right page. Download the same bytes
served from GitHub and verify them. Quit the old app, replace it, and check
that both services start, the saved Chat and provider credential work, and
the notice clears. Complete when the release owner has evidence for every
supported architecture and can enable the production feed. R1–R3, KTD1–KTD4.

### Work Graph

U1 can start with fixtures. U2 follows U1. The signer-independent parts of U3
can run in parallel with U1 and U2. U3 needs the release decisions to qualify
live artifacts. U4 needs U2, qualified U3 artifacts, and GitHub test release
authority.

### Verification Contract

| Gate | Cases and pass condition |
| --- | --- |
| U1 · R1–R3 | Stub GitHub with Req. Cover newer stable, exactly 24 hours old, too recent, future publication time, equal, older, malformed or oversized JSON, invalid tag, draft, prerelease, missing or wrong architecture asset, an unexpected URL in the response, `304` across the age threshold, `404`, rate limits, timeout, and an expired cached result. Verify opt-out during a request, overlapping manual and automatic checks, restart with saved opt-out, settings read and write errors, and zero real requests from dev, test, and Server. |
| U2 · R1–R3 | Use the existing Settings and Chat LiveView tests and the Link contract suite. Check the banner IDs, link, owner-only access, asynchronous updates, saved switch, manual check with the switch off, pending and failure states, and no banner before sign-in or setup. Check a narrow Chat window and the Desktop tray in the authorized packaging test. |
| U3 · R2 | Demonstrate that missing assets, invalid signatures, version or CPU mismatches, and failed notarization block publication. Verify the final disk image and enclosed app with macOS signature, stapling, and Gatekeeper checks. |
| U4 · R1–R3 | Use the two-build scenario to prove download, version transition, process exit and startup, data access, Keychain continuity, and banner clearance. Test a failed check while the app has an open conversation. |

Run the focused ExUnit files from the repository root, then run the supported
`mix precommit` alias. Use the normal Phoenix browser workflow for UI checks
with fixtures. The packaged Desktop build and GitHub test release need explicit
execution authority. [Settings tests](../../test/jidoka_web/live/settings_live_test.exs) · [Chat tests](../../test/jidoka_web/live/chat_live_test.exs) · [Link tests](../../test/jidoka_link/contract_test.exs) · [Mix alias](../../mix.exs)

### Rollout and Recovery

Ship the checker with the first qualified signed Desktop release. An older
build without the checker must obtain that release through the usual download
instructions. Keep the feed disabled for builds without an approved destination.
Publish a complete stable draft with the appropriate latest-release designation.
If a release fails qualification, keep it in draft. If a published release
must be withdrawn, remove it from the stable feed and check that subsequent
metadata requests suppress its notice. Give affected users a corrected release
with a higher version. Before an app downgrade, confirm the old build accepts
the migrated database. Use the documented backup and restore procedure if it
does not. [Desktop recovery](../operations/storage.md#desktop-start-backup-and-restore)

### Risks and Assumptions

- The local `origin` identifies `mikehostetler/jidoka_v5`. The available
  GitHub lookup could not establish its visibility or confirm that it will
  host customer releases. The public-feed design assumes a public GitHub
  release destination. A private destination needs a distribution access decision.
- A signed Git tag does not verify the bytes of a release asset. The first
  delivery relies on release qualification and macOS verification of the
  installer. If the product adds installation from the app, use Livebook's
  Tauri pattern with `latest.json`, signed updater archives, a pinned public
  key, and one native owner of installation. First prove that the BEAM and
  SeaweedFS processes stop and the data lock releases before replacement.
  [Tauri updater](https://v2.tauri.app/plugin/updater/) · [Storage lifecycle](../operations/storage.md#desktop-start-backup-and-restore)
- The system setting applies to one Desktop install and its data directory.
  A provisioning or automation token stays in the release environment. A
  packaged app does not include that token.

### Open Planning Decisions

| Owner | Decision | Effect |
| --- | --- | --- |
| Release owner | Confirm which GitHub repository users can access and whether the metadata and installer can be public. | Blocks production configuration in U1 and live qualification in U4. If the destination is private, settle access before adapting the checker. |
| Release owner | Confirm the production Developer ID and Team ID, the notarization credentials, and which macOS architectures ship. | Blocks final signing in U3 and the U4 upgrade test. Check Keychain continuity from any previously distributed builds. |
| Product owner | Decide whether Hosted notifications or install from the app belong in a later release. | Deferred for the proposed first delivery. |

### Definition of Done

The owner sees a current, applicable release notification in Chat, can control
checks in Settings, and can reach the GitHub release with the signed installer.
The release has passed the publication checks. The two-build upgrade preserves
data and Keychain access, and `mix precommit` passes.

### Planning Sources

Jidoka source was inspected in the current worktree at `dc94d08`. The Livebook
web findings use the v0.19.11 source and the Desktop findings use public main
and the v0.19.11 release assets. The plan check uses source inspection and
document checks. Live installer and release checks belong to implementation.

## Adapter Results

Canonical Markdown is this file. The request requires no derived format or
tracker artifact.
