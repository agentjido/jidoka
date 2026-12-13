---
title: Jidoka browser and Link authentication
type: implementation-plan
date: 2026-11-25
last_reviewed: 2026-11-25
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Jidoka browser and Link authentication

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- Let the Jidoka owner sign in with GitHub, Google, Magic Link, or a trusted Phoenix host. Let that owner authorize a client to work through JidokaLink.
- Resolve sign-in methods to the saved Jidoka owner. Issue a separate Link credential with explicit permissions for a client.
- This document authorizes planning only. Implementation, provider registration, and release each need their own authorization.
- A Jidoka implementer can start with owner provisioning and Magic Link. The release operator supplies the provider credentials and production hostname before staging tests.

## Product Contract

### Summary

Standalone web and Server use Ash Authentication. Pickle signs in its own users and supplies the authorized actor to Jidoka. A signed-in owner can give a client limited access over native Link WebSocket, MCP, A2A, or the ACP bridge.

### Problem Frame

Jidoka currently uses password or local-device browser sign-in. Pickle mounts Jidoka's sign-in pages alongside its own app. Link accepts configured machine credentials and has no way to issue remote access under the human owner's identity.

### Actors

- The Jidoka owner, including an authorized Pickle user mapped to that owner.
- A remote client that acts for the owner, such as an MCP desktop client or an ACP editor.
- An unattended Link client, such as an Agent integration or a peer Jidoka installation.
- The release operator or host integrator who configures identity providers and the allowed host account.

### Requirements

| ID | Required behavior |
| --- | --- |
| R1 | Standalone web and Server support Ash sign-in through Magic Link, GitHub, and Google. A developer can sign in from `/dev/mailbox` using normal `mix phx.server`. |
| R2 | Pickle mounts Jidoka at `/jidoka` using its existing Phoenix endpoint. Its authenticated, authorized host user resolves to the Jidoka owner on HTTP and LiveView. |
| R3 | A signed-in owner can issue and revoke a Link credential with selected operations and exact targets. The credential acts for the same Jidoka owner. |
| R4 | MCP, A2A, native Link WebSocket, and ACP accept Link credentials through their supported transports. Link enforces the credential's grants and Jidoka enforces resource access. |
| R5 | Existing configured Link clients retain their machine identities, grants, and connection instructions. Preserve the owner UUID and existing Chat ownership during upgrade. |

### Key Flows

1. The operator provisions the owner email. The owner signs in from a one-use email link and can then link GitHub and Google in Settings.
2. The Pickle operator binds one authorized host account to the Jidoka owner. The host session admits that account to `/jidoka` and Jidoka resolves the same owner record.
3. The owner selects a protocol, operations, and targets in Settings. Jidoka shows the generated Link credential once. The client uses it to connect. The owner can revoke it from Settings.
4. An unattended client uses its existing runtime credential. Link applies the grants for that machine identity.

### Acceptance Examples

- A local developer starts Phoenix, requests a link, opens `/dev/mailbox`, and signs in. On Server, the same owner can sign in through either linked provider and open the same private room.
- An allowed Pickle user opens `/jidoka`, reconnects LiveView, and downloads an authorized attachment. A signed-out or unbound Pickle user is denied. The allowed user can issue a Link credential from the embedded Settings page.
- The owner grants one client access to one Agent. MCP lists only the granted tools. A2A can use the granted Agent and task operations. Native Link and ACP can complete a permitted conversation. A client with a different grant cannot use a known out-of-scope target ID.
- Revoking a credential denies new requests and ends its open Link WebSocket and subscriptions. Other credentials continue to work.

### Success Criteria

Each browser path resolves the saved owner. Each network transport resolves a credential to an identity and grants before it dispatches work. A source test and an actual client prove the paths on both the root mount and the Pickle mount.

### Scope Boundaries

The first release supports one owner per Jidoka installation, manually provisioned Link credentials, and the existing unattended clients. This plan treats standalone web as Jidoka serving its own Phoenix endpoint. Packaged Desktop uses its current local-device sign-in for this release. Protocol-driven OAuth discovery and client onboarding are a separate release decision described below.

### Key Decisions

- The host owns sign-in for a host-authenticated mount. Jidoka owns the account mapping and resource permissions.
- The first release uses a Link credential issued after browser sign-in. This gives each transport one route to the same identity model.

### Rejected Alternatives

Direct reuse of Google, GitHub, or browser session tokens at Link would put browser credentials in remote clients and would give Link no independent target grants or revocation. Link accepts credentials issued for Link and the requested endpoint.

### Dependencies

The pinned Ash Authentication strategies, Swoosh and a Server mail adapter, organization-owned provider registrations, the existing Link adapters, and the Jidoka database and migrator. [Dependency pins](../../mix.lock) · [Pickle setup](../operations/embedded.md)

### Outstanding Questions

The release operator must supply the GitHub organization and canonical HTTPS hostname before registration. Decide separately whether the release also needs automatic OAuth connection from MCP clients that accept only a URL, and whether packaged Desktop needs provider login. These decisions can extend the release scope.

### Sources

The current request and prior browser-auth direction govern the scope. The repository defines the existing owner, mounts, and operation paths. [Browser routes](../../lib/jidoka_web/routes.ex) · [Onboarding rules](../architecture/onboarding.md) · [Link contracts](../architecture/module-boundaries.md)

## Planning Contract

### Product Contract Preservation

The direct request supplies the browser and protocol outcomes. The proposed first release uses owner-issued credentials. Automatic MCP OAuth is a separate interoperability milestone.

### Current System

- Accounts persists one `node_owner` and keeps Ash session tokens in `jidoka_auth_tokens`. Ordinary development selects the Desktop auth profile and already mounts the Swoosh preview. The password registration gate matches registration paths. [User resource](../../lib/jidoka/accounts/user.ex) · [Auth configuration](../../config/config.exs) · [Mailbox route](../../lib/jidoka_web/router.ex) · [Registration gate](../../lib/jidoka_web/plugs/registration_gate.ex)
- `jidoka_routes/2` installs Jidoka's HTTP session loader and LiveView hook for every mount. Onboarding requires the saved owner. Chat membership uses the Jidoka user ID. [Routes](../../lib/jidoka_web/routes.ex) · [Onboarding](../../lib/jidoka/onboarding.ex) · [Room principal](../../lib/jidoka/chat/rooms.ex)
- `ExternalAccess` resolves `JIDOKA_LINK_CLIENTS` tokens to `{:agent, client_id}` and exact operation and target pairs. MCP, A2A, and the Link WebSocket share that lookup. ACP uses the WebSocket over a subprocess bridge. `Catalog` applies grants and Chat checks room and task access. The socket retains the context from its upgrade and its event stream checks membership when it sends an event. [External access](../../lib/jidoka_link/external_access.ex) · [Link socket](../../lib/jidoka_web/link_socket.ex) · [ACP client](../../lib/jidoka_link/acp.ex) · [Catalog](../../lib/jidoka_link/catalog.ex) · [Subscriptions](../../lib/jidoka_link/subscriptions.ex)

### Target System

```text
Ash sign-in or verified host session -> saved Jidoka owner -> browser access
                                                        -> issue Link credential
Link credential -> protocol and grant checks -> Link context -> Jidoka permission checks
```

| Client | Connection | Authentication and authorization |
| --- | --- | --- |
| Native Link | `/link/websocket` or `/jidoka/link/websocket` | Use the existing Phoenix bearer subprotocol. Validate at upgrade. End the connection and subscriptions on expiry or revocation. |
| MCP | `/api/mcp` or `/jidoka/api/mcp` | Send a bearer on every request. Use the grant-filtered tool catalog. Bind any session and request ownership to the credential identity, including for two credentials of the same owner. |
| A2A | `/api/a2a/<agent-id>` under either mount | Send a bearer for the Agent Card and RPC calls. Keep the bearer scheme in the Agent Card. Apply Agent grants plus Chat ownership to send, read, and cancel. |
| ACP | Existing stdio bridge | Give the bridge a native Link credential in `JIDOKA_LINK_TOKEN`. It authenticates its WebSocket and inherits expiry and revocation. It reports an actionable connection error if credentials fail. |

### Key Technical Decisions

- **KTD1. Preserve the local owner identity.** Accounts owns provisioning and provider bindings. Provision an explicit owner email. Gate owner creation at the account action. The public Magic Link flow and OAuth callbacks authenticate existing owners. Persist a provider key and stable provider subject with a unique constraint. Initial provider linking requires the existing owner session and an OAuth transaction bound to that session. This preserves existing Chat IDs and supports distinct provider email addresses. (R1–R2, R5. U1–U3.)
- **KTD2. Select browser authentication at the mount.** Support `jidoka_routes "/jidoka", auth: PickleWeb.JidokaAuth`. Let the adapter resolve a verified host account from the HTTP connection and from a trusted host session reference on LiveView mount. Use an explicit stored binding from host namespace and stable account ID to the Jidoka owner. Apply Jidoka's existing setup and permission checks after resolution. Use the host's login, logout, and LiveView disconnect hooks. Provide a trusted host operation to remove a binding and revoke credentials issued through it when the host withdraws access. (R2–R3, R5. U3–U4, U7.)
- **KTD3. Persist independently revocable Link credentials.** Store an opaque credential ID, a digest of a 32-byte cryptographically random secret, owner ID, optional host binding ID, label, allowed transport, exact operation and target pairs, expiry, and revocation time. Show the secret once. Use a 30-day initial lifetime, displayed at issuance. ACP uses the native Link transport grant. Validate grants against the published catalog and the issuing owner's target access. Support rotation by issuing a replacement and revoking the old credential. Keep legacy machine credential lookup and the `operator` grant configuration working. Give managed credentials a distinct format and check legacy configuration for collisions before rollout. (R3–R5. U4–U6.)
- **KTD4. Apply credentials at the shared Link boundary.** Accounts verifies the credential and owner through a narrow transport-neutral `Jidoka` call. Link constructs the existing `{:human, owner_id}` context with the credential's grants. A server-assigned credential ID identifies transport sessions, while the owner ID identifies domain actions. Keep existing `{operation, target}` checks, adapter allowlists, and domain membership checks in force. Reject provider tokens, session cookies, magic links, and wire-supplied principal or grant fields as proofs of Link authority. (R3–R5. U4–U7.)
- **KTD5. Enforce credentials for the life of the connection.** Verify HTTP requests each time. Recheck managed credentials before returning a deferred result or resuming an MCP stream. Terminate managed WebSockets at expiry and on revocation. Publish revocation after it commits. Subscribe to revocation notifications before the socket's final validity check and confirm validity before processing a new frame or forwarding an event. Close the associated event stream on disconnect. Keep the existing WebSocket upgrade refusal. MCP and A2A return HTTP 401 for missing or invalid credentials and use their current operation-level denial for valid clients that lack a grant. Accepted Chat work can complete. A client whose credential is revoked loses access to the result. (R3–R5. U5–U6.)

### System Boundaries and Change Surface

| Surface | Planned change |
| --- | --- |
| Accounts and storage | Add identity bindings and managed Link credentials. Keep the current user and session token records. Generate additive PostgreSQL and SQLite changes. Append the PostgreSQL migration IDs to `Jidoka.Migrator`. Document a new version-pinned upgrade for existing hosts and the current version for fresh installs. [Migrator](../../lib/jidoka/migrator.ex) |
| Browser | Add Magic Link forms and sender, optional configured provider routes and owner-only linking, and Link credential management in Settings. Use an explicit runtime base URL to build links and callbacks. Preserve existing password sign-in during rollout so operators can enroll an existing owner. [Sign-in](../../lib/jidoka_web/live/sign_in_live.ex) · [Settings](../../lib/jidoka_web/live/settings_live.html.heex) |
| Link and host | Pass verified identity from each transport into the shared Link lookup. Keep HTTP APIs outside the browser session pipeline. The host session permits browser credential issuance through a CSRF-protected operation. Remote callers supply a bearer. [Embedded routes](../../lib/jidoka_web/routes.ex) · [Link entry point](../../lib/jidoka_link.ex) |
| Operations | Filter secrets in Phoenix, upstream proxy logs, and ACP output. Log credential ID, transport, action, and outcome for issuance and revocation. Use opaque IDs in logs and protocol errors. Update the embedded guide and replace the older authentication runbook sections with current client instructions. [Current runbook](../operations/authentication.md) |

**Automatic OAuth for MCP.** The initial credential path supports clients that accept an explicit bearer. URL-only OAuth clients need a configured authorization server that issues tokens for the exact MCP resource URL. The pinned Arbor MCP plug already provides resource-server validation and metadata support. A follow-on spike should select a compatible issuer that can reuse the owner sign-in or accept a host-provided identity. Prove the `401` discovery challenge, the host-root protected resource metadata route for `/jidoka/api/mcp`, client registration and PKCE, issuer and audience validation, and mapping authorized scopes to Link grants. Verify the result with a target MCP client before adding it to release acceptance. For ACP, the optional interactive path uses the protocol's advertised authentication methods and needs a bridge that can initialize before opening a Link socket. A2A expects credentials to be acquired out of band. [Arbor MCP Plug](../../deps/arbor_mcp/lib/arbor_mcp/http_plug.ex) · [MCP authorization](https://modelcontextprotocol.io/specification/2026-07-28/basic/authorization) · [ACP authentication](https://agentclientprotocol.com/protocol/v1/authentication) · [A2A authentication](https://a2a-protocol.org/latest/specification/#73-client-authentication-process)

### Implementation Units

| Unit and dependencies | Change and completion signal |
| --- | --- |
| **U1. Owner and Magic Link** · R1, R5 · no dependencies | Extend Accounts owner provisioning and Ash configuration. Add `Jidoka.Mailer` delivery, one-use confirmation, and a generic request result. Exercise the hosted path in normal development. The existing owner UUID survives the upgrade and an unknown address cannot claim the installation. |
| **U2. GitHub and Google** · R1, R5 · U1 | Add provider identity storage and owner-bound linking in Accounts and Settings. Use runtime client settings and canonical callback URLs. Direct callbacks from unlinked accounts cannot create a user. Both linked provider identities sign in as the same owner. |
| **U3. Pickle actor bridge** · R2, R5 · U1 | Add the mount option, bind the authorized host account, and resolve and validate the actor on HTTP and LiveView. Reuse host login and logout. Provide the host binding removal operation. Test reconnect, attachment access, unbound accounts, and host logout. |
| **U4. Issue and revoke Link credentials** · R3, R5 · U1 | Add additive storage, credential management in Settings, and Accounts validation. Reject invalid grant shapes and show the secret once. Record the host binding when entered through U3's mount. Prove persistence across restart, separation from browser sessions, transport limits, expiry, and revocation. |
| **U5. MCP and A2A** · R4, R5 · U4 | Use the shared Link credential lookup in both HTTP plugs. Bind Arbor request and session identity to the credential. Verify grant-filtered tools, Agent Cards, and send/read/cancel as the correct owner. Test that two credentials of one owner cannot reuse each other's protocol sessions and that revocation denies deferred replies and stream resume. |
| **U6. Native Link and ACP** · R4, R5 · U4 | Use the same lookup on the standalone endpoint socket and the mounted upgrade handler. Enforce lifetime for commands and events, clear subscriptions, and surface the disconnect in ACP. Prove the existing machine path still connects. |
| **U7. Release integration and guides** · R1–R5 · U2, U3, U5, U6 | Run the full browser and protocol flows against standalone and Pickle. Connect host binding withdrawal to credential revocation. Verify new installs and an upgrade, and update the operator guides. Use offline test model replies for protocol checks. |

### Work Graph

Start U1. After U1, U2, U3, and U4 can proceed. U4 supplies the credential interface used by U5 and U6. U3 and U4 agree on the stored host-binding ID before U7 connects withdrawal and revocation. U7 integrates U2, U3, U5, and U6.

### Verification Contract

| Requirement | Evidence and pass condition |
| --- | --- |
| R1 · U1/U2/U7 | In normal Phoenix development, follow the message from `/dev/mailbox`. Check replay, expiry, and unknown email in the auth suite. In authorized staging, complete GitHub and Google linking and sign-in, then confirm both return the original user ID. |
| R2 · U3/U7 | In Pickle, sign in using host authentication and open the mounted dashboard. Prove connected LiveView, reconnection, attachments, denial for an unbound host account, and access removal on host logout or binding withdrawal as applicable. |
| R3 · U4/U7 | Mint and revoke from both mounts. Verify credential ownership and digest-only persistence. Prove a different protocol, an expired credential, and a revoked credential are denied. Prove a host binding withdrawal revokes credentials issued under that binding. |
| R4 · U5/U6/U7 | Run MCP list and tool call, A2A card and task calls, a native Link subscription, and an ACP stdio prompt. Use the expected scoped bearer for each. Prove grant and room isolation, MCP session isolation, and idle socket and subscription shutdown after expiry or revocation. |
| R5 · U1/U3–U7 | Run the same configured machine client fixture before and after the change. On fresh and upgraded schemas, compare owner and room IDs, confirm the pinned migration version and re-run the upgrade to prove it is safe to retry. Verify SQLite through the normal test profile and PostgreSQL through local Phoenix and Pickle. |

Run the focused checks and then the repository gates from the Jidoka checkout. These commands use local test databases and fixtures. The Pickle browser test uses its own Jidoka database.

```sh
mix test test/jidoka_web/authentication_test.exs test/jidoka_web/mcp_test.exs test/jidoka_web/a2a_test.exs test/jidoka_link
MIX_TEST_PARTITION=_signal_integration mix test test/integration
mix precommit
```

### Rollout and Recovery

1. Apply the additive Jidoka migrations before starting the new code. Back up the Jidoka database and keep the current owner ID. Test the new version against an upgraded copy before enabling providers.
2. Enable Magic Link and verify delivery. For staging and production, configure separate provider clients and a mail delivery adapter. Register the GitHub OAuth App under the owning organization. Register `https://<jidoka-host>/auth/user/github/callback` and `https://<jidoka-host>/auth/user/google/callback` on the respective providers for the planned root mount. Use separate development credentials for localhost. [GitHub OAuth App registration](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/creating-an-oauth-app) · [Google web client registration](https://developers.google.com/identity/protocols/oauth2/web-server#creatingcred)
3. Confirm the owner can sign in and issue credentials on each mount. Stop rollout if owner access, existing clients, or saved Chat ownership regress. If an application rollback is necessary, retain the additive tables and use the previous authentication path and configured machine credentials. After an authentication incident, review and revoke any affected credentials before restoring their acceptance. Revert a schema version only on a disposable copy or after a reviewed backup and recovery decision.

### Risks and Assumptions

- Verify credential lifetime at the adapter boundary. A connection can remain open after browser logout. The owner controls a manually issued Link credential independently, and removal of a host identity binding revokes credentials issued through that binding.
- Both the Link grant and Chat membership must permit a room or turn action. Use the same owner ID in the browser and remote calls. Keep human, machine, and transport session identifiers distinct.
- Tests with fake providers prove local admission and routing. The staging check proves the actual provider settings and mail delivery.

### Open Planning Decisions

- Release operator. Supply the organization, production hostname, and sender settings before the provider and mail staging checks. Local implementation can start with fixtures.
- Product owner. Decide whether to add URL-only MCP OAuth before release and whether to add OAuth to packaged Desktop. The implementation units above deliver the explicit bearer path and current Desktop local sign-in.

### Definition of Done

All seven units meet the verification contract. Browser and Link resolve to the expected actor. The owner can grant and revoke access through each supported mount. All four remote surfaces observe the same grant policy and existing machine clients pass their regression tests. Installation and upgrade guides include authentication, credential setup, and the applicable migration version.

### Planning Sources

- [Link test ladder](2026-11-24-link-integration-test-ladder.md) · [Hex integration plan](2026-11-25-0900-jidoka-hex-integration-plan.md) · [Migration and storage operations](../operations/storage.md)
- [Ash Magic Link strategy](https://ash-authentication.hexdocs.pm/dsl-ashauthentication-strategy-magiclink.html) · [Ash GitHub strategy](https://ash-authentication.hexdocs.pm/dsl-ashauthentication-strategy-github.html)

## Adapter Results

- The canonical plan is this Markdown file.
