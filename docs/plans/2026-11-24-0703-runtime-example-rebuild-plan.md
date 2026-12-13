# Rebuild the Agent Runtime through executable examples

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

Keep `Jidoka.Jido` as the single Jido instance. Replace the current `Jidoka.Runtime` execution path in a test-first change. Start with one saved Agent, one input, one durable Thread, and an explicit end to the run. Add each runtime capability when a failing example shows which behavior is missing.

This is the proposed implementation order. The earlier cutover plan remains a source for compatibility, migration, and webhook requirements. Its table rename and webhook work follow the execution examples in this approach. [Inbox cutover plan](2026-11-23-2103-runtime-inbox-cutover-plan.md)

## What the first example proves

Use a small AI Agent that answers one message. Save its definition through `Jidoka.Agents` and run an exact revision. Use real Jido, the selected database, and a deterministic inference fixture. The current tests already supply a saved ReAct Agent and an inference fixture. Keep the provider response controlled so the test can check the exact Thread. [Existing AI fixture](../../test/jidoka/runtime_test.exs#L314) · [Jido instance](../../lib/jidoka/jido.ex)

The acceptance test runs this sequence through a small transport-neutral entry point on `Jidoka`.

1. Establish the Agent's stable Address and activate the exact saved revision. Wait until Jido reports readiness.
2. Open a caller-owned `Jido.Session` and send one `jido.ai.request` Signal with the Session in trusted context. Wait for the Turn result.
3. Check that the reply belongs to the same request, Session, and Thread. Append its entries with Jido's Session API. Save the closed Session document, including the Thread, in `jidoka_sessions`.
4. Passivate the Agent activation. Read the closed Session again after restarting the supervised Jido instance. The transcript contains one user message and one assistant message in order. The read leaves the Agent passivated.

For this finite example, **close** means close the conversation to further input and passivate the Agent. The Session remains readable. Later examples give Session close and Agent residency independent controls. Reuse the native Session codec and the existing Session table. Keep the Session ID and Chat's foreign key. [Session context and result checks](../../lib/jidoka/runtime/conversation.ex#L71) · [Session schema](../../lib/jidoka/runtime/sessions/session.ex) · [Chat Session relationship](../../lib/jidoka/chat/agent_binding.ex#L146)

The first example runs synchronously in the caller process. Reuse Jido for the activation and Turn. Use one database write for the closed Session document. The test can use an isolated database and an explicit stable Agent ID. If the execution outcome becomes uncertain, return that outcome and leave retries to the recovery example. If passivation fails after publication, retain the saved Session ID and report the cleanup failure. A caller can inspect the saved result without sending the input again.

## Replace the old execution path

- Start with the new acceptance test. Preserve the existing Runtime tests as evidence of behavior and failure cases. Rewrite or retire each test when its product contract has a new home or an explicit disposition.
- In the first green change, remove the old delivery supervisor and dispatcher from the execution path. Disconnect or remove callers and delegates for suspended features in the same change. Keep one active execution path and one Jido instance. The compiled ingress controller currently has no route. The Session resource still has a Chat relationship. Check test callers, release checks, Ash domain registration, and application startup before removing modules. [Runtime children](../../lib/jidoka/runtime/supervisor.ex) · [Public facade](../../lib/jidoka.ex#L164) · [Ingress controller](../../lib/jidoka_web/controllers/ingress_controller.ex) · [Router](../../lib/jidoka_web/router.ex)
- Withhold the replacement from installed databases until the cutover proves that it can account for accepted work. Preserve saved definitions, checkpoints, Session IDs and history, Inbox rows, credentials, and pending acknowledgements. Reuse the current namespace in the application. Use fixtures for the first change. Before any installation cutover, classify outstanding work and require a decision before replay or adoption. Treat physical table changes as a separate migration. [Current storage contract](../operations/storage.md#agent-runtime-cutover)

## Add one example at a time

| Example | Start with a failing test that proves this outcome | Boundary it tests |
| --- | --- | --- |
| **1. One Agent and one closed Thread** | The end-to-end example above returns the saved transcript and leaves no resident Agent. A rejected result or failed write does not publish a successful Session. | Jidoka can host Jido and persist a conversation with a small Runtime. |
| **2. Two Turns in one Session** | Send one message, passivate the Agent, then send a second message to the same Session. The second Turn sees the first exchange. A second Session stays isolated. Closing the first Session rejects new input. | Thread continuity follows the saved Session. Agent restoration follows its stable Address and pinned revision. |
| **3. One interrupted publication** | Stop execution after Jido commits and before Jidoka saves the Thread. Recover by the same Turn ID. Also stop after the product write and before acknowledgement. Both paths produce one append and one recoverable outcome. | Jido retains the result. Jidoka needs enough durable request identity to find it and reconcile publication. Start from the native result handoff before choosing the shape of a product receipt. |
| **4. A burst for several cold Agents** | Queue several inputs per Agent. Only the eligible head for each Agent enters Jido. A blocked head does not block another Agent. Reads and idle inventory checks leave cold Agents cold. | This is the first example that needs durable queuing and bounded admission across Agents. Grow an Inbox from this contract. Add the Agent webhook after the Inbox works through the Elixir facade. |
| **5. A wait and a scheduled input** | For the wait, passivate the Agent and check that inspection leaves it cold until an authorized response or deadline. The original Turn and receipt settle. In a separate test, a due schedule occurrence starts a new Turn through the Inbox while its Agent is cold. | A wait continues accepted work. A schedule starts new work. Each needs its own wake policy. Use the pinned Jido APIs and prove how each path recovers after restart. |
| **6. A root with one declared worker** | Activate the root, run one handoff, and stop the root with member work pending. Reactivate it and recover the same member ID and state. Exercise retained-result acknowledgement and confirm pending work survives any activation restart. | Jido owns member lifecycle and checkpoints. Jidoka accounts for the root's product identity and the resources its team uses. |

Examples 1–4 form the initial sequence. After example 4, waits, schedules, and topology can each advance as a focused example. Add a package integration through an example that names the actual host binding, the expected effect, and what recovers. For example, use a named Realm binding and check the files a restored Agent can still access. A package can remain unavailable if the pinned Jido API cannot meet its recovery contract.

## Prove the control plane at fleet size

Build a repeatable test workload with hundreds, then 1,000 managed Agent identities. Include both saved-only definitions and bound, passivated Agents with checkpoints. Start with a small working set. Increase the simultaneous work while keeping the total fleet size fixed. Repeat with waiting Turns, scheduled work, and a few topology roots when their examples pass.

Check that startup and inventory reads do not activate the fleet, that only eligible work wakes Agents, and that a restart preserves accepted work. Measure peak resident activations and memory, time from acceptance to admission, cold activation time, and checkpoint reads and writes. Count member activations as well as roots. Check that a burst drains within the selected admission bound and that waiting work can stay cold. Measure this workload before selecting a production residency limit or changing the dispatcher.

## How to work each example

Write the acceptance test first. Verify that it fails for the missing behavior. Use `start_supervised!/1`, process monitors, and explicit barriers for restart and failure tests. Use real Jido and the selected database. Substitute the provider response or clock when the scenario needs control. Then write the smallest Runtime change that passes the test and rerun the earlier examples.

Run focused `mix test` checks as each example lands and `mix precommit` before completing the implementation change. Prove persisted behavior on both storage targets before a release. Use the separate Server-target workflow only when the implementation request authorizes it. Test removal of obsolete code and migration of stored data as separate acceptance conditions. [Storage test case](../../test/support/storage_case.ex) · [Repository workflow](../../AGENTS.md)
