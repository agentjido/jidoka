---
title: Integrate the Chat room components
date: 2026-11-24
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
---

# Integrate the Chat room components

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

Use the [Chat design spike](../design-spikes/chat-component-mockup.html) to build the
real room view and a developer component preview. Finish when LiveView renders
every component in the spike. This request authorizes local implementation and
verification. The current Codex goal owns execution.

## Product Contract

- **R1** Apply the design to the existing Chat screen for room members and Agent
  direct messages. Preserve the sidebar, room links, history, posting, and the
  Operator `@op` flow. Route application data through JidokaLink.
- **R2** Build small, reusable Phoenix components. Render Markdown, tables,
  highlighted code, and the full text of long messages. Support code copying.
- **R3** Show every component from the spike in a development LiveView. Use
  local fixtures for features that need additional application behavior. Keep
  this preview as the reference for the component set.
- **R4** Verify the preview inventory, responsive layout, and the live room
  flow. The release application uses the existing Chat data model and routes.

## Planning Contract

### Current System and Target

[ChatLive](../../lib/jidoka_web/live/chat_live.ex) owns URL state, history
streams, forms, membership, and reply subscriptions. Its template renders the
sidebar and the current room or thread. The spike is a standalone page with
its own styles and simulated application state.

### Key Technical Decisions

- **KTD1** Keep `ChatLive` and its routes as the application entry point.
  Build room, message, composer, and thread components as function components.
  Keep the forms, stream IDs, pagination, and authorization in the current flow.
- **KTD2** Scope styles to Chat and use existing theme tokens. Reuse the
  MDEx and Lumis rendering used in the workbench. Keep raw markup disabled for
  message input. Use the existing single-message Link read when a user opens
  text that a timeline page shortened.
- **KTD3** Use a development-only LiveView at `/dev/chat-components`. Render
  the shared components with fixture data. Use native disclosure controls and
  visible seeded examples for features that have no live action.

### Implementation Units

| Unit | Depends on | Requirements | Outcome and check |
| --- | --- | --- | --- |
| U1 | Initial | R1, R2 | Replace the inline room presentation with shared components. Run the existing room and DM tests, plus a long Markdown message check. |
| U2 | U1 | R2, R3 | Render seed scenarios with the shared components and small components for activity, evidence, requests, and composer states. Assert each inventory item through the development LiveView. |
| U3 | U1, U2 | R4 | Inspect the rendered preview in the browser. Check the live Qwen room and Operator DM. Run `mix precommit`. |

The critical path is U1 → U2 → U3. There are no open planning decisions.

### Component Inventory

| Mockup area | Required preview examples |
| --- | --- |
| Room | Identity, people and Agents, participant and mobile menus, search, room details, load history, date divider, activity event, new messages |
| Messages | Agent and person rows, status and role labels, reply context, message action menus, receipts, failed send and retry, reactions, thread count |
| Analysis and evidence | Agent activity steps, failed and canceled checks, analysis disclosure, Markdown, highlighted code and copy, table, inline image, link preview, file and image cards, sources, attachment previews, workspace entry |
| Cards and requests | Action card, permission request, decision request, decision activity and outcome |
| Composer | Text and mention, add menu and Agent picker, attachment chips, reply context, queue edit and send, responding and typing states, stop |
| Panels | Thread root, replies and composer, thread summary and resolve, workspace panel |

### Verification Contract

- Run `mix test test/jidoka_web/live/chat_live_test.exs test/jidoka_web/live/chat_preview_live_test.exs`.
- Open the component preview. Inspect each inventory group at desktop size and
  check the responsive layout at a narrow width.
- Use the browser to add Operator to a room, send an `@op` prompt, and verify
  the Qwen reply appears in its thread. Reopen an Operator direct message.
- Run `mix precommit` and record the results outside this plan.

### Rollout and Recovery

The application uses its current routes, dependencies, and database schema.
The development route is controlled by the existing `dev_routes` setting.
The component change can be reverted without a data migration.

### Definition of Done

The production Chat page uses the shared components and the existing Link
flow. The development LiveView renders every inventory item. Focused tests,
browser checks, and the project precommit command pass.

### Planning Sources

- [Design spike](../design-spikes/chat-component-mockup.html)
- [Current Chat template](../../lib/jidoka_web/live/chat_live.html.heex)
- [Link boundary](../architecture/module-boundaries.md)

## Adapter Results

Markdown is the canonical plan.
