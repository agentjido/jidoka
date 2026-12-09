---
title: Multiplayer Chat through Jidoka Link
type: implementation-plan
date: 2026-12-07
artifact_readiness: proposed
---

# Multiplayer Chat through Jidoka Link

## Product contract

One hosted Jidoka installation has one owner and separate accounts for invited people. The owner shares a group room by adding an email address. The recipient confirms sign-in by email, opens the room, and can read, search, post, reply in threads, and see who has the room open. The same human ID identifies the author and the person in the online list. A person can open the room in several tabs and appears once.

The owner can remove someone from one room or disable their account across the installation. The owner can also revoke a native Link credential. Each action takes effect on connections that are already open.

Use invite-only group rooms. A room invitation grants access to its saved messages, including messages from before the invitation. Show this fact before the owner confirms. The owner can create a new room for a conversation that needs a fresh transcript. Start with text, threads, and replies from an Agent that has passed a room access check. Keep attachment transfer, interactive cards, and Agent authoring on the owner side for this release. Offer collaborator sign-in on standalone hosted Jidoka. Embedded hosts, Desktop, and guest MCP, A2A, and ACP access are later decisions.

## What changes

| Area | Current behavior | Proposed change |
| --- | --- | --- |
| Accounts and email | The `User` resource has a unique email and one `node_owner`. Registration creates the owner. The magic-link request selects the owner by email. | Add an explicit collaborator enrollment action and account status. Reuse the existing confirmation flow for enrolled people. Keep public account creation closed. [User resource](../../lib/jidoka/accounts/user.ex#L99) · [Browser auth](../../lib/jidoka_link/browser_auth.ex#L75) |
| Browser and owner pages | The completed-setup gate admits a signed-in user to one LiveView group that includes Chat, Settings, and Workbenches. Some Settings operations rely on that route. | Add an owner-only route gate and a separate Chat entry for members. Apply the role at each browser-facing Link operation. Send collaborators to `/chat` after sign-in. [Routes](../../lib/jidoka_web/routes.ex#L124) · [LiveView auth](../../lib/jidoka_web/live_user_auth.ex#L9) · [Settings operations](../../lib/jidoka_web/live/settings_live.ex#L235) |
| Link identity | Browser Chat grants require the owner. Managed credentials use the owner ID as the human principal. | Give browser sessions and native Link credentials for the same member the same `{:human, user_id}` principal. Evaluate the account, operation grant, and room membership at Link. [Browser Chat grants](../../lib/jidoka_link/operations/authentication.ex#L68) · [Managed Link context](../../lib/jidoka_link/managed_access.ex#L93) |
| Rooms and messages | Chat supports human members, membership checks, author IDs, and retries scoped to the author and room. | Reuse these records. Add owner-authorized enrollment and removal through Link. Return display names from room-authorized reads and keep the saved author ID. [Membership changes](../../lib/jidoka/chat/rooms.ex#L119) · [Message author](../../lib/jidoka/chat/posts.ex#L183) · [Retry key](../../lib/jidoka/chat/posts.ex#L247) |
| Live updates | Link owns room and Turn subscriptions. It checks room access when it forwards events. | Add an authorized Presence subscription to the same stream. Link handles removal, expiry, and cleanup for both clients. [Subscription operations](../../lib/jidoka_link/operations/subscription_commands.ex#L9) · [Event delivery](../../lib/jidoka_link/subscriptions.ex#L82) |

## Authentication and access

### Invitation and browser session

1. The owner selects **Invite to room** and enters a display name and email address. Link checks that the caller is the installation owner and owns the invite-only group room. It calls a public Jidoka operation to find or create the collaborator account and add the room membership. Use the existing room write lock and one database transaction for those changes. Repeating the invitation for the same normalized email and room returns the same account and membership. A failed write grants no access and sends no email.
2. After commit, send the existing confirmation email. The invitation grants room access before the first sign-in. Use the normal sign-in page to request another link. Give the same response for known and unknown email addresses on the public request form. The current mail sender logs delivery failures and returns success. The owner UI must report room access and email delivery as separate results. [Magic Link sender](../../lib/jidoka/accounts/magic_link_sender.ex#L8)
3. When the recipient confirms or reconnects, Link checks the active account and the stored browser session. Reuse Ash token expiry and revocation. On disable, revoke outstanding sign-in links, browser tokens, and native credentials for the account. Advance a per-account revision so an open session cannot regain access after re-enable. Sign-out ends streams for that browser session. A fresh sign-in is required after re-enrollment.

### What each actor can do

| Actor | First-release access |
| --- | --- |
| Installation owner | Setup, Settings, Workbenches, private Operator Chat, group room creation, invitations, account disable, and credential administration. |
| Collaborator in the browser | List their own shared rooms. Read room details, history, messages and search results. Post text and thread replies, mention an approved room Agent, and subscribe to transcript and presence changes. |
| Collaborator on native Link | Use those room actions for the one room on their credential. Open the room by its ID. A room credential has no installation room-list grant. |
| Agent or existing machine client | Continue through its existing identity and grants. An Agent in a shared room needs an explicit review of room history, tools, and Realm access before pilot use. |

Start the collaborator grant list with `chat.rooms.list` for browser scope, `chat.rooms.get`, `chat.history`, `chat.message.get`, `chat.search`, `chat.post`, `subscriptions.subscribe`, and the new presence grant. Add a grant only for a product action with a check. Resolve display names within authorized room and message results. For the pilot, use an Agent with a room-scoped transcript and no tools or Realm access. Chat LiveView currently calls the global Agent list on mount and can post attachments through a local Link operation. Give the collaborator screen an inventory from the visible room. Check direct LiveView events and the attachment controller at Link as well as route navigation. Require an eligible role for each owner-only call. [Chat mount](../../lib/jidoka_web/live/chat_live.ex#L27) · [Local attachment post](../../lib/jidoka_web/live/chat_live.ex#L770) · [Attachment download](../../lib/jidoka_web/controllers/chat_attachment_controller.ex#L6)

### Native Link credentials

Let a signed-in collaborator issue a credential for one room to use with `/link/websocket`. The member receives the secret in their own session. The owner can inspect metadata and revoke the credential. Store the collaborator’s subject ID and room ID on the credential record. Reuse the current digest, expiry, and server-side revocation. Use a distinct stored credential type that the previous release rejects on its existing `link`, `mcp`, and `a2a` transport checks. The new adapter uses the existing native Link endpoint and builds an exact room grant set for this type. Existing records take the current owner path. Add a test with a populated old schema to verify both mappings on upgrade and rollback. [Credential resource](../../lib/jidoka/accounts/link_credential.ex#L27) · [Token checks](../../lib/jidoka/accounts/access_store.ex#L155)

Resolve every collaborator context from server-verified data. Wire requests contain room IDs and operation inputs. Recheck account and credential validity for commands and outgoing events. For collaborator room lists and room actions, require an active membership in an invite-only group owned by the installation owner. Revoke a member’s credentials for that room when their membership ends so another invitation cannot reactivate them. Deny the existing owner-only approved-post path for collaborator tokens. [Approved Chat post](../../lib/jidoka_link.ex#L78) · [WebSocket checks](../../lib/jidoka_web/link_socket.ex#L39)

## Presence and live access

1. Add `chat.presence.changed` as an event selector on `subscriptions.subscribe`. Require the exact `chat.presence` grant for the room. The subscribe reply includes `subscription_id` and the initial list of online human IDs and display names. Each change event carries the room ID, subscription ID, and updated list. A full list is small at the existing 50-participant cap and lets clients replace stale state.
2. Start a Link-owned `Phoenix.Presence` child after `Jidoka.PubSub` and the Chat runtime. Track a small registration process per stream on an internal room topic using the human ID as its key. The registration and event stream monitor each other. Phoenix Tracker links to the process it tracks, so its failure ends the registration without ending the transcript stream. Subscribe before taking the first snapshot. Refresh from Presence when Phoenix reports a diff. Return only active room members’ display names and IDs. LiveView and the WebSocket consume the same Link Signal. [Jidoka supervision](../../lib/jidoka/supervisor.ex#L18) · [Phoenix Presence](https://phoenix.hexdocs.pm/Phoenix.Presence.html)
3. On unsubscribe, room switch, expiry, or connection exit, untrack that connection. A Presence-only stream also listens for that person’s room access changes. Use the committed membership change to stop delivery to a removed member and untrack their room connections. Send the affected stream a terminal subscription event with its handle and no room content. Recheck membership before forwarding queued data. If the registration exits after a tracker failure, end its subscriptions with a retryable reason. Clients subscribe again while the transcript stream continues. On reconnect, get a new roster and catch up from the transcript cursor. [Membership change notification](../../lib/jidoka/chat.ex#L121) · [Link lifecycle](../../lib/jidoka_link/subscriptions.ex#L82) · [History cursor](../architecture/module-boundaries.md#L192)

A Phoenix Channel could handle Presence for the browser. It would add a second room admission path and leave native Link clients with a different interface. Use the existing Link stream for both clients.

## Implementation tasks

Mike accepts the product decisions and the pilot. The implementation assignee owns each task. The table lists the evidence needed to accept the task, including the checks that must pass before the next release step.

| Task | Result | Acceptance evidence |
| --- | --- | --- |
| P1. Guard owner access | Owner-only HTTP and LiveView entry points plus role checks at browser-facing Link calls. Release with collaborator admission off. | A non-owner fixture with a valid session and an unconsumed email link cannot gain browser access while admission is off. It cannot open Settings or Workbenches, call privileged Chat events, or get owner data. The installed owner can still use all existing sign-in paths. This becomes the oldest release that may run after collaborators are enrolled. |
| P2. Enroll and disable accounts | Additive account changes, invite and removal operations, mail flow, and session revocation. | On PostgreSQL and SQLite, simultaneous invitations create one account and one membership. A room write failure leaves no enrollment from that attempt. Unknown addresses get the same public response. Pending links and old sessions fail after account disable, including after re-enable. |
| P3. Deliver browser Chat | Shared room list, author names, exact Link grants, and a Chat-only entry. | Two signed-in accounts post under different names. Reusing the same retry key on both accounts creates one post for each author. An unrelated account cannot read, post, subscribe, or download a room attachment. A removed member can still open their other rooms. |
| P4. Deliver scoped native Link | Real collaborator credentials and shared Link policy. | A native client posts under the same ID as its browser session. Its credential cannot open another room or use another protocol. Expiry and revocation close an idle socket. A restored database accepts old owner credentials and the compatibility release rejects collaborator credentials. |
| P5. Deliver Link Presence | Roster, cleanup, and reconnect through existing Link subscriptions. | Two tabs for one member produce one entry. The final exit removes it. Room removal ends an idle presence-only stream and queued delivery. Switching rooms ignores events for the old handle. Restart and reconnect restore the roster and recover saved posts without duplicates. |
| P6. Verify the hosted pilot | Owner invites and removes collaborators. Both clients share the transcript and online list. A reviewed room Agent can reply. | Run the browser flow in the Codex in-app browser with two sign-ins. Run the native WebSocket flow with real credentials. Verify the Agent cannot read the owner’s private Operator history or exercise owner tools. Check mail delivery, migration, and rollback on a hosted test installation. Keep development routes disabled on the pilot host. Run `mix precommit` and verify both storage targets in CI. |

```mermaid
graph LR
  P1[Owner access checks] --> P2[Account enrollment]
  P2 --> P3[Browser Chat]
  P3 --> P4[Native Link credentials]
  P3 --> P5[Link Presence]
  P4 --> P6[Hosted pilot]
  P5 --> P6
```

## Rollout and recovery

1. Ship and verify P1 before the first collaborator account or token. Apply the additive migrations before enabling invitations. Test a copy of an existing installation with real owner IDs, room memberships, and old credential records. Retain the owner IDs and existing authorization records during the upgrade.
2. Turn admission on for the hosted pilot after the operator verifies email delivery. Add an invite-only group with two test members. Verify transcript visibility and both kinds of revocation. Use a reviewed room Agent for the pilot. The built-in Operator has Link permissions that can reach other rooms it belongs to. [Operator grants](../../lib/jidoka_link.ex#L157)
3. To stop the pilot, turn collaborator admission off. Reject collaborator HTTP and WebSocket entry plus new commands and event delivery, and close open streams. Keep the additive schema and transcripts. If the application must roll back, use the P1 release or a later compatible release. The current pre-P1 browser path is unsafe for a database with enrolled collaborators. Verify the kill switch and rollback before enabling the pilot.

## Check record

On `d834ac4`, `mix precommit` passed with 1,002 tests on the default SQLite test target. Standalone checks using Phoenix 1.8.17 and PubSub 2.4.1 confirmed room separation, multi-tab grouping, explicit untrack, and cleanup on process exit. A tracker failure killed the isolated registration while its monitoring process continued. The implementation checks above cover the proposed changes. The product decisions for review are full history on invitation, hosted email sign-in, and native Link credentials that cover one room. Beadwork `jidoka-069` tracks the proposal.
