---
title: Reorient Jidoka around Chat
type: implementation-plan
date: 2026-11-14
last_reviewed: 2026-11-14
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Reorient Jidoka Around Chat

## Goal Capsule

- **Objective:** Make Chat the user-facing conversation surface for every conversation, including a direct message with one Agent.
- **Means:** Treat a direct message as a normal Chat Room with one Agent binding. Keep Sessions as internal per-Agent execution history behind Chat.
- **Authority:** This plan defines local Jidoka changes. It does not grant commit or push authority.
- **Sequence:** Execute after the durable Agent work contract. Complete it before the recovery-loop extraction.
- **Success condition:** Users enter and continue all Agent conversations through Chat Rooms, while Agent management remains separate.

## Product Contract

### Decisions

- Chat is a core product capability.
- A direct message is a Chat Room with one human owner and one Agent binding.
- A multi-Agent conversation is the same room type with more Agent bindings.
- Session is an internal execution and model-history record for one room binding. It is not a separate user conversation surface.
- The Room Message transcript is the user-visible conversation authority.
- One-Agent rooms use response policy `:always`.
- Multi-Agent rooms use explicit mentions by default.
- Each new direct-message thread creates a new room. Jidoka does not enforce one room per owner and Agent.

### Required User Flows

1. The owner lists recent Chat Rooms.
2. The owner creates a direct room by selecting one Agent.
3. The owner creates a multi-Agent room by selecting several Agents.
4. The owner opens a room and reads its ordered transcript.
5. The owner posts a message and receives durable Agent replies.
6. The owner can start another direct room with the same Agent.
7. Onboarding creates and resumes its room through the same Chat contract.
8. Agent pages can start a Chat, but they do not own conversation history.

### Scope

In scope:

- Chat Room, Agent binding, Session binding, and Room Message behavior
- Chat list and room LiveViews and routes
- Migration of the Agent workbench conversation UI to Chat
- Onboarding Chat use
- Direct and multi-Agent room tests
- Chat recovery and durable work integration

Out of scope:

- External federation or DASP transport
- File attachments, voice, video, and reactions
- Public room sharing or multiple human members
- General large-module splitting
- Deleting old unattached Session data

## Planning Contract

### Technical Design

#### Chat service

- Add bounded room-list queries for one owner.
- Add room close or archive status if the UI needs removal from recent rooms.
- Keep Agent bindings durable and validate the full binding set.
- Create one Session per Agent binding before that Agent accepts room work.
- Use the durable Agent Operation contract for each selected Agent response.
- Publish each visible response to the Room Message transcript exactly once.
- Keep a stable correlation from Room Message to Session Request and Agent Operation.

#### Web surface

- Add authenticated Chat routes, such as `/chat`, `/chat/new`, and `/chat/:room_id`.
- Use LiveView streams for room lists and transcript messages.
- Add explicit DOM IDs for room creation, room navigation, the transcript, mentions, and the composer.
- Remove direct Session selection and conversation state from the Agent workbench.
- Add a `Start chat` control on an Agent page that creates a one-Agent room or opens a newly created room.

#### Existing data

- Keep existing unattached Sessions readable through internal APIs during this change.
- Do not show them as Chats without a valid Room and binding.
- Do not add compatibility rooms or guessed ownership.
- A later retention decision can remove unattached Session data.

### System Boundaries

- `Jidoka.Chat` owns user-visible rooms, members, bindings, and Room Messages.
- `Jidoka.Sessions` owns per-Agent model history and Session Requests.
- `Jidoka.Agents` owns durable Agent Operations.
- `Jidoka.Runtime` remains the only Agent lifecycle and Jido AgentServer boundary.
- Web calls only public `Jidoka` or context APIs.

## Work Units

### U1 - Complete the Chat query and command contract

- Add room listing, direct-room creation, multi-Agent creation, close behavior, and stable public views.
- Add owner, binding, and idempotency tests.

### U2 - Build the Chat-first LiveView surface

- Add room list, room creation, room transcript, mention selection, and composer behavior.
- Use the existing product design system and responsive layout.

### U3 - Move direct conversation out of the Agent workbench

- Replace Session controls with `Start chat` and recent-room navigation where useful.
- Remove Agent-workbench transcript and streaming state that Chat now owns.

### U4 - Align onboarding and recovery

- Route onboarding through the same Chat commands.
- Prove restart recovery for one-Agent and multi-Agent rooms.

## Verification

```sh
mix test test/jidoka/chat_test.exs
mix test test/jidoka/sessions/recovery_test.exs
mix test test/jidoka_web/live/onboarding_live_test.exs
mix test test/jidoka_web/live/agent_workbench_live_test.exs
mix jido_v3.recovery
mix precommit
```

Add focused Chat LiveView tests when the new files are created. Test outcomes through room and transcript DOM IDs, not raw HTML.
