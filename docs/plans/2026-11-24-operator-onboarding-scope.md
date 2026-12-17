# Operator onboarding refactor scope

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

## Outcome

On first run, the owner names Jidoka's built-in `Operator` Agent, connects a
model, and finishes setup. The form starts with `Jido` as the display name.
The same Agent uses the verified model and keeps its display name after an
application restart. Build the first-run interface in `JidokaWeb`. Send every
product interaction through `JidokaLink`.

## Behavior before the refactor

The review used commit `7260f55`.
[Onboarding architecture](../architecture/onboarding.md) · [Implementation plan](2026-11-24-operator-onboarding-plan.md)

- First run opens `OnboardingLive` at `/`. The name field already defaults to
  `Jido`. The temporary Guide Agent stores the name and selected connection.
  Its supervised session keeps this state across browser reconnects. An
  application restart can discard it.
- Desktop allows discovery before the local owner claim. Hosted setup requires
  the owner before discovery. Both require the owner for provider writes and
  verification. The LiveView already calls the local Link interfaces for
  authentication, onboarding, and inference. The onboarding response includes
  the Guide's internal state machine.
- Finish runs a text probe for the selected model and writes
  `onboarding.completed`. The name and verified model stay in the temporary
  Guide session. The LiveView and the completed first-run gate send the
  signed-in owner to `/agents`.

## Delivery scope

1. Replace the Guide conversation with a short first-run form in `JidokaWeb`.
   Let the owner set the name and select an available text model. Keep the
   current owner claim and sign-in rules. Reuse Inference discovery and let
   the owner add a provider key when needed. Show progress while discovery or
   verification runs. Let the owner retry or select a different model after a
   failure. Remove the staged Guide messages and fixed presentation delays.
   [Onboarding LiveView](../../lib/jidoka_web/live/onboarding_live.ex) · [Link inference operations](../../lib/jidoka_link/operations/inference.ex)
2. Add a code-defined Operator with a fixed identity. Proposed stored ID is
   `operator`. Keep the display name and selected model as configuration for
   that identity. Reuse the Agent revision store and its AI Plugin model
   configuration. Use the verified provider-qualified model reference. Keep
   credentials in the Inference vault and preserve the model aliases. Reserve
   the identity in Agents so that general authoring cannot create a second
   Agent at that ID or replace the built-in definition. Use the existing
   Runtime path when the Operator receives its first Turn.
   [Agent definition format](../../lib/jidoka/agents/definition.ex#L8) · [AI Plugin model configuration](../../lib/jidoka/agents/definition.ex#L177) · [Runtime activation](../../lib/jidoka/runtime.ex#L19)
3. Use local Link operations for setup status, model discovery and provider
   actions, and completion. Use `JidokaLink.BrowserAuth` for the browser
   authentication flow. Link operations call the public `Jidoka` API. Keep
   setup policy, verification, and storage behind that API. Check the
   authenticated caller for each owner-only request. Return setup data, stable
   errors, and the saved Agent ID. Retire the Guide Agent, its OTP child, and
   the Link operations that expose its state. Reconcile the authentication
   callbacks and setup gates with the new contract.
   [Web boundary](../architecture/module-boundaries.md#dependency-direction) · [Authentication callback](../../lib/jidoka_web/controllers/auth_controller.ex)
4. Finish setup after the backend verifies the selected model and saves the
   Operator configuration. One completed request must identify one saved
   Operator. Save the Agent and the completion setting in one transaction.
   A different record at the reserved ID must report a conflict and leave
   setup open. Completion must use the verification result for the exact
   selection. [Onboarding completion](../../lib/jidoka/onboarding.ex) · [Agent create and conflict behavior](../../lib/jidoka/agents/store.ex)

The delivery scope covers first-run setup and the initial Operator
configuration. Later changes to the Operator name or model, additional built-in
Agents, remote onboarding operations, and a factory-reset change are outside
this scope. Update the onboarding architecture and module boundary documents
when the refactor lands.

## Product decisions

- **First screen after setup.** Open a private Chat with the Operator. Use
  Link to open the room and read the display name. Check the completion
  redirect, root gate, and default destination after sign-in.
  [Chat](../../lib/jidoka_web/live/chat_live.ex) · [Entry gate](../../lib/jidoka_web/plugs/onboarding_gate.ex)
- **Existing installations.** The core scope targets a fresh database. For an
  installation with `onboarding.completed` but no Operator, keep the current
  entry path. If an existing definition uses the reserved ID, report the
  conflict and preserve its data. [Agent revision storage](../../lib/jidoka/agents/store.ex)

## Completion checks

- Start with an empty database. Finish once with `Jido` and once on a separate
  database with a custom name. Read one Operator through Link in each case.
  Check its stable ID, saved name, verified model, and completion status after
  a restart. Send one deterministic Turn through the normal Link Chat path
  and check that it uses the configured model.
- Exercise no-model discovery, a failed probe, and a retry with a different
  model. Check that a failed probe leaves setup open. Repeat a successful
  request, submit from two tabs, and interrupt completion after the Agent
  write. Check that each successful path returns the same Agent ID and creates
  one initial revision.
- Exercise the Desktop and Hosted access rules. Check that an unauthenticated
  or non-owner request cannot save a key, verify a model, or finish setup.
  Check that rendered pages, Link replies, and logs contain no provider key.
- Use the existing LiveView and Link test suites for the public flow and the
  two storage targets for persistence checks. Check that all first-run
  product calls from Web go through the Link facade or its browser
  authentication adapter. Run `mix precommit` for the implementation.
  [LiveView tests](../../test/jidoka_web/live/onboarding_live_test.exs) · [Onboarding tests](../../test/jidoka/onboarding_test.exs) · [Local Link tests](../../test/jidoka_link/local_facade_test.exs)
