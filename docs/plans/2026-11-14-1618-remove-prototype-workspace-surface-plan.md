---
title: Remove the prototype workspace surface
type: implementation-plan
date: 2026-11-14
last_reviewed: 2026-11-14
artifact_contract: kata-plan/v1
artifact_readiness: implementation-ready
domain: software
execution: code
product_contract_source: direct-request
---

# Remove the Prototype Workspace Surface

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Goal Capsule

- **Objective:** Remove the hard-coded Customer Operations prototype from the production Agent workbench.
- **Means:** Delete the fake records, workspace events, component markup, tests, and workspace-only styles. Preserve the real Agent builder, Agent conversation, direct Action execution, and Agent inspection surfaces.
- **Authority:** This plan defines local Jidoka changes. It does not grant commit or push authority.
- **Success condition:** The production UI contains no fake workspace data or fake save behavior, and all real Agent workbench behavior passes its focused tests.
- **Next executor:** A Jidoka UI implementation worker.

## Product Contract

### Requirements

- **R1:** No production route renders the Customer Operations prototype.
- **R2:** No production event reports that fake customer data was saved.
- **R3:** Agent creation, selection, conversation, Action execution, lifecycle controls, and Stored, Derived, and Runtime inspection remain available.
- **R4:** The removal does not delete `Jidoka.Workspaces`. Its retention is owned by the capability-retention review.
- **R5:** The untracked design-spike artifacts remain unchanged unless a separate request includes them.

### Scope

In scope:

- `lib/jidoka_web/live/agent_workbench_live.ex`
- `lib/jidoka_web/live/agent_workbench_live.html.heex`
- `lib/jidoka_web/live/agent_workbench_live/components.ex`
- Workspace-only rules in `assets/css/agent_workbench.css`
- Focused Agent workbench tests

Out of scope:

- A real Agent-generated application canvas
- Changes to `Jidoka.Workspaces`
- A general split of the large Agent workbench module
- A visual redesign of the remaining workbench
- Changes under `docs/design-spikes/`

## Planning Contract

### Technical Design

1. Remove `@workspace_customers` and all `workspace_*` assigns.
2. Remove the workspace event handlers and `workspace_customers/0` helper.
3. Remove `<.workspace_canvas>` and all open, close, and maximize controls.
4. Remove the `workspace_canvas/1` component and its fake form.
5. Remove CSS selectors that only support the prototype. Keep shared workbench rules.
6. Remove prototype-only tests. Strengthen tests for the real Agent conversation and inspection surfaces when their layout changes.
7. Keep the current `/agents`, `/agents/new`, and `/agents/:agent/:panel` routes in this unit.

### Protected Behavior

- Keep `<Layouts.app>` and `current_scope` use.
- Keep the current LiveView stream and form rules.
- Keep unique DOM IDs for remaining controls.
- Do not introduce a LiveComponent only to move existing code.
- Do not change public Agent APIs.

## Work Units

### U1 - Remove prototype state and behavior

- Delete the fake records, assigns, event handlers, helper, markup, and component.
- Remove prototype-only tests.
- **Acceptance:** `rg` finds no Customer Operations records, workspace customer events, or workspace canvas component in production code.

### U2 - Remove isolated styling and repair layout

- Remove workspace-only CSS.
- Repair the remaining one-pane layout at desktop and mobile sizes.
- **Acceptance:** The Agent conversation, builder, and inspection views have no empty canvas column or workspace control.

### U3 - Verify the remaining workbench

- Run the focused LiveView tests.
- Run format, compile, and `mix precommit`.
- **Acceptance:** All checks pass and no unrelated file changes enter the diff.

## Verification

```sh
rg -n "workspace_customer|workspace-customer|workspace_canvas|Customer Operations|@workspace_customers" lib assets test
mix test test/jidoka_web/live/agent_workbench_live_test.exs
mix precommit
```

Review the final diff for accidental removal of real conversation, Agent, or Action behavior.
