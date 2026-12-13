# Run a saved Agent

**Delivered in [Jidoka #16](https://github.com/agentjido/jidoka/pull/16) · Beadwork `jidoka-e5x` and `jidoka-5s4`**

See the [29-area index](../../architecture/layers/README.md) for current ownership,
remaining proposals and the follow-up work in `jidoka-s51`.

A host supplies the ID of a saved Agent and the work to do. Jidoka selects the revision, runs the Agent and saves the outcome. The host needs no worker, Session, model name or storage configuration for each call.

## The host call

```elixir
Jidoka.run("reviewer", "List the two changes that need a test.")
# {:ok, %{"status" => "completed", "output" => "...",
#         "turn_id" => "...", "session_id" => "..."}}
```

Use this call from a trusted Elixir host with a configured Jidoka instance. [Jidoka](../../../lib/jidoka.ex) delegates to the [host adapter](../../../lib/jidoka/runtime/run.ex) and the existing [Runtime](../../../lib/jidoka/runtime.ex). See the [working example](../../operations/embedded.md#run-a-saved-agent).

- **Text** uses the saved Agent’s standard `jido.ai.request` route. Jidoka generates a fresh Turn ID for each call. Two identical prompts can be two different jobs.
- **Retry** uses `Jidoka.run(agent_id, text, turn_id: id)`. A host that must recover after disconnect selects the ID before its first call. Scope it to the Agent.
- **Custom Action** uses `Jidoka.run(agent_id, signal)` with a supported input and reply. Use the Signal’s ID. Never guess an Action by position or accept a second ID.
- **Advanced use** stays in Runtime. Keep background receipts, trusted callbacks, schedules and open multi-Turn Sessions there. The simple call runs one Turn with its own Session.

### What the caller can rely on

| Situation | Response and effect |
| --- | --- |
| Completed | Return `{:ok, saved}` with the existing string keys after persistence. |
| Saved failure or final block | Return `{:error, {:run_failed, saved}}`. Keep the original status and IDs. |
| Invalid input, missing Agent or unsupported route | Return a specific error before model or tool work. Do not select another Agent. |
| Agent occupied | Return `{:error, :busy}`. Do not queue another job. |
| Timeout, pending review or uncertain submission | Return `{:error, {:turn_outcome_unknown, id}}`. Check `Jidoka.Runtime.headless_outcome(agent_id, id)`. Never resubmit solely because the saved result is missing. |
| Saved retry | Reuse the saved outcome for matching input. Reject changed work with `{:error, :turn_conflict}` before delivery. |

## Implementation order

All eight steps are closed. The dependencies below explain the original order.

| Step | Needs | Deliverable | Evidence to finish |
| ---: | --- | --- | --- |
| 1 | — | Add two [host tests](../../../test/jidoka/runtime_session_test.exs). Use text with a saved [AI Agent](../../../test/support/agents/ai_session_agent.ex) and a Signal with an [Action Agent](../../../test/support/agents/action_session_agent.ex). | Run without manual activation. Check saved output, IDs and route errors. Repeating text without an ID starts new work. |
| 2 | 1 | [Agent definitions](agents.md) supply the selected revision to [execution](execution.md). | After an edit, prove which revision runs on a warm worker and after restart. |
| 3 | 2 | [Storage](storage.md) commits the outcome. [Turns](turns.md) protect request identity and recovery. | Interrupt before submission, after execution and after saving. Recover a confirmed result once. An uncertain request stays pending. A conflicting retry has no effect. |
| 4 | 3 | [History](history.md) reads committed results. [Schedules](schedules.md) reuse one ID per slot. | One execution can have two delivery attempts. The saved run appears once. A damaged page returns an error. |
| 5 | 3 | [Inference](inference.md) keeps the selected account. [Traces](traces.md) explain each attempt. | Prove isolation or reject the binding. Keep secrets out of traces. |
| 6 | 3 | Apply [memory](memory.md) and [Realm](realms.md) rules before simplifying [Actions and tools](tools.md). | Denied tools cause no effect. Old notes and checkpoints stay readable. |
| 7 | 1 | Measure [Sessions and context](sessions.md) on the existing multi-Turn path. | Report the cost of one additional Turn separately from restore. Preserve every entry and tool pair. |
| 8 | 4, 5, 6, 7 | Verify the host workflow, update the embedding example and reconcile all 12 checks. | Repeat the first call, an intentional retry and a new job on both databases. Record exact results and remaining limits. |

## Decisions that remove friction

- **Recover before selecting a new revision.** A retry of a saved request reads its original result even after an edit. New work uses the latest saved revision at admission. Never replace a busy worker.
- **Give each fact one owner.** Jido executes the Turn. Runtime coordinates recovery. SessionStore commits the transcript, outcome and index. History, callbacks and traces consume those records. Keep a single execution path and run index.
- **Keep optional features optional.** Direct models still work. The owner or a trusted host can [select a named account](../../operations/embedded.md#select-an-inference-account) for a specific revision.

## Local verification

The [SQLite and PostgreSQL tests](../../../test/jidoka/runtime_session_test.exs)
exercise a cold call, an edit during execution, a competing caller,
restart during review, a matching retry and a new job. Use `mix precommit`
and `MIX_TARGET=server mix test --seed 0`. Both use offline models.

| Layer | Decision and evidence |
| --- | --- |
| Agent definitions | Share the configuration read. Older drafts remain readable. A draft or isolated test still has separate eligibility checks. |
| Agent execution | The host selects a saved version once for new work. The revision test recovered the old result after an edit and ran new work on version 2. |
| Storage | The existing Session head holds the reservation. Changing its token rolled back the block and index. A retry made one result visible. |
| Turns | One caller submitted the job. A second received `:busy`. An interrupted append recovered a retained result after restart. A review successor was acknowledged by its terminal ID. |
| History | A damaged row stopped the page. After repair the same cursor worked. Equal timestamps kept a stable order across restart. |
| Schedules | The slot ID guards new work. A failed delivery could run again without repeating execution. |
| Inference | Two Agents use different [named accounts](inference.md) for the same model and Signal ID. The review test rotates a key during a wait. |
| Traces | Positive usage and explicit measured zero are distinguishable. Old zero counters have unknown availability. Private arguments stayed out of trace metadata. |
| Operator memory | Both paths enforce UTF-8 byte limits for writes. Old keys stayed readable in the correct room. At 65 notes, the collection kept the newest 64. |
| Realms | A profile edit or archive changes future access. An open writer kept its original grant until close. |
| Actions and tools | Both Flows accepted the last permitted reply. Standard ReAct exposed a private tool in a shared context. Keep Operator reasoning and the saved Action references. The ninth Lua call had no effect. |
| Sessions and context | [Forty measurements](../../../test/load/README.md#separate-active-history-from-inactive-sessions) showed that full validation and append cost more than window selection at depth 256. Keep validation and the current storage layout. |

## Compatibility and recovery

Old Runtime receipts remain readable. Use the current reader to reconcile
reserved requests before a rollback. An earlier reader cannot identify a
pending reservation. Do not clear a reservation or issue a new ID to force
an uncertain job to run again. Hosts with custom schedule IDs can use
`identity: :legacy` until they migrate at a slot boundary.

Host migration 17 adds two nullable fields to usage records. The new
run call is local. See [Jido #599](https://github.com/agentjido/jido/pull/599)
for the inference callbacks and validation changes. Research is recorded
in `jidoka-lgq` and follow-up testing in `jidoka-5s4`.
