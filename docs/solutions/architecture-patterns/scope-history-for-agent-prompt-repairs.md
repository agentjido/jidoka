# Scope history for Agent prompt repairs

Use the current Operator Turn for a self-contained repair. When a repair
depends on an earlier decision or an exact test result, search the private
Operator Chat and pass the selected entries to a new repair Session. Give
the repair Agent the original failed input, expected and observed replies,
and the current base prompt. Ask it to cite the evidence and keep the
proposal subject to owner approval.

## Release Notes Reviewer pilot

The initial Operator missed the owner-approved migration exception when its
lookup did not find the earlier policy. A proposed prompt also put the
general omission rule in conflict with the migration exception. Use the
same exact-term lookup guidance in both paths and put a specific exception
before the general rule. Check both the original failure and an input where
the general rule must still apply.

In the guided Luna pilot, each path ran once. Timing and model tokens cover
the repair request. The checks ran on the prompt each path proposed.

| Path | Cited the policy | Reviewer checks | Model tokens | Time |
| --- | --- | --- | ---: | ---: |
| Current Operator with lookup guidance | Yes | 3 of 3 passed | 5,866 | 4.8 s |
| New Session with summary only | No | No proposal to test | 2,709 | 13.3 s |
| New Session with scoped history | Yes | 3 of 3 passed | 1,091 | 4.6 s |

The pilot measured the repair path in isolation. The default workflow also
uses the parent Operator to select evidence, check the recommendation, and
submit a draft. The pilot gives no measurement of that combined cost.

Run the default workflow fixture with
`mix test test/jidoka/runtime/repair_handoff_test.exs`. It uses a simulated
model and checks that the child receives only the selected history, the
revision changes only after approval, and the original and regression
inputs pass on the new revision.
