# Operator onboarding implementation plan

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

Status: implemented

## Product contract

- R1. First run in `JidokaWeb` lets the owner name the built-in `Operator`.
  The initial display name is `Jido`. The stored ID is `operator`.
- R2. The owner selects a text model and can save a provider key. Setup
  verifies and saves the chosen model before it opens a private Chat with
  the Operator. The owner can send a message from that screen.
- R3. Browser product requests use `JidokaLink`. Preserve the Desktop local
  claim and Hosted registration rules. The owner alone can save keys and
  finish setup.
- R4. Retries and concurrent submissions create one initial revision. The
  name and model survive a restart. Generic authoring cannot change Operator.

Apply this flow to a fresh database. A completed installation without an
Operator keeps its current entry page. Provisioning Operator for those
installations is a separate rollout decision. An existing definition at
`operator` is protected from replacement during setup. [Scope](2026-11-24-operator-onboarding-scope.md)

## Technical decisions

- KTD1. Define Operator in Agents with the Jido AI Plugin. Build a portable
  Agent document from the code definition. Save the display name and canonical
  model reference in its first revision. Runtime can then run it through the
  usual Chat path. Reserve the ID in the Agents write API.
  [Definitions](../../lib/jidoka/agents/definition.ex) · [Runtime](../../lib/jidoka/runtime.ex)
- KTD2. Submit the name and model together. Check owner identity in Onboarding
  before the probe. Verify the exact canonical model. Serialize completion and
  write the Agent revision and completion setting in one database transaction.
  A failure rolls back both writes. Completed requests return the existing
  Operator ID. [Storage transaction pattern](../../lib/jidoka/storage/checkpoints.ex)
- KTD3. Keep form state in LiveView. Link exposes status, discovery, provider
  actions, and completion through local selectors. The status response carries
  access facts, the initial display name, and the completed Agent ID. Remove the
  Guide process and its route callbacks after moving their callers.
  [Module boundaries](../architecture/module-boundaries.md#dependency-direction)

## Work units

| Unit | Outcome | Depends on | Evidence |
| --- | --- | --- | --- |
| U1 | The owner can discover, verify, and save one Operator through Link. | None | Link and backend tests cover exact model, failed probe, retries, authorization, and reserved ID. |
| U2 | First run and sign-in open a private Chat with the configured Operator. The Guide process is retired. | U1 | LiveView and authentication tests cover setup, provider errors, the legacy entry, and the Chat composer. |
| U3 | Operator replies through the normal Chat runtime. Architecture and setup docs describe the same flow. | U1, U2 | A deterministic Chat test checks the model and saved reply. Run `mix precommit` and check persistence on both storage targets when available. |

## Completion checks

Verify the default and a custom name, owner permissions, the saved model,
a failed probe and retry, concurrent finish, and rollback on a failed
completion write. Reopen the first-run entry in a new session. Check that
the saved Agent opens in Chat and that a Turn uses the selected model. Use
the in-app browser to reset an isolated app database, scan an active LM
Studio server, select a Qwen model, and send a prompt. Check that rendered
pages and Link responses contain no provider key.
