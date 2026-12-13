---
title: Chat sidebar for rooms and Agent direct messages
schema: kata-plan/v1
artifact_readiness: implementation-ready
---

# Chat sidebar for rooms and Agent direct messages

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

Give the owner one place to open Chat rooms, start a direct message with
an Agent, or return to the built-in Operator.

## Product Contract

- R1. Show Rooms and Direct messages beside the active conversation. Let
  the owner create a named room and open saved rooms.
- R2. Let the owner select a saved Agent and open its private Chat. Use
  the Agent display name. Reopen the same Chat on repeat selection.
- R3. Pin the saved Operator by name. Preserve its durable definition
  and the backend reservation of its ID. The sidebar has no delete action.
- R4. Send all data requests through JidokaLink. Preserve existing room
  links, membership checks, and message history.

The first-run flow already opens the Operator's Chat. Keep that destination
and make the sidebar available there. [Onboarding](../architecture/onboarding.md)

## Planning Contract

The current Chat page uses one list for all rooms and hides it in the
Operator's private Chat. It can create groups and can open an Agent DM
from the Agent page. The new sidebar gives both actions to the Chat owner.

- KTD1. Reuse Link's room and Agent operations. Chat marks a standard
  one-to-one Agent DM in its local room view so the sidebar can pin the
  Operator's DM once. Keep other rooms and DMs in their existing lists.
- KTD2. Use LiveView streams for room lists and update the active row
  when the owner moves between conversations. Keep loaded pages when the
  owner opens a thread.
- KTD3. Keep the sidebar and shared application rail distinct. Use Jidoka
  colors and icons. Stack the sidebar and conversation on narrow screens.
- KTD4. Renew the message field on a successful post so it clears for a
  follow-up. Keep the same retry key and text on a failed post.

| Unit | Depends on | Proof |
| --- | --- | --- |
| U1. Expose the standard Agent DM identity and validate saved Agent targets through Link. | None | Link tests cover repeat open and an unknown Agent. |
| U2. Add navigation, room creation, and Operator and Agent DM entries. | U1 | LiveView tests cover links, selection, saved labels, and the pinned Operator. |
| U3. Check browser layout and conversation actions. | U2 | Open a room, switch to a DM, and send a follow-up in the browser. Run `mix precommit`. |

This change reuses the current database schema and room URLs. A code
rollback leaves room and Agent data available to the previous UI.
[Chat backend](../../lib/jidoka/chat.ex) · [Link operations](../../lib/jidoka_link/operations/chat.ex) · [Module boundaries](../architecture/module-boundaries.md)
