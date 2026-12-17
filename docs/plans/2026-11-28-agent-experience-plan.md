# Create and improve Agents in Jidoka

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

The owner can describe a task, approve a Jido Agent, and get a useful reply.
When a test fails, the owner can inspect the result, approve a correction,
and compare the new result with the original. The Chat keeps its place while
the owner reviews Agent work. The owner accepts the result.

## Design ideas

| Approach | Value | Decision |
| --- | --- | --- |
| Keep every action in the transcript | The conversation keeps all context. Long tests and proposals push replies and the next action out of view. | Keep messages in the transcript and give approvals and tests one place beside it. |
| Lead with an Agent dashboard | A dashboard can show saved Agents, health, and activity. The owner still needs to open a Chat to tell the Operator what to do. | Add this when the work includes monitoring many Agents. |
| Lead with a guided setup form | A form shows the required fields. It makes the owner translate an idea into configuration. | Start with an editable prompt and use structured fields at approval time. |

The first milestone uses the current private Operator Chat and its saved
drafts, revisions, and isolated tests. Use the existing approval checks and
keep the current test input when you run a saved correction.

## Implementation order

- `jidoka-5jn.1` Add a Create Agent entry, editable starters, a keyboard
  shortcut to send, and a sidebar filter for saved Agents.
- `jidoka-5jn.2` Put drafts and tests in Agent work. Show the pending approval
  count and let the owner start a test for a saved Agent and open its source
  result from a revision or rerun.
- `jidoka-5jn.3` Check both tasks together. In a signed-in browser, create an
  Agent, approve it, find it, test it, fix it, and rerun the same input. Check
  that both results stay after reload. Verify the narrow layout and keyboard
  controls. Run `mix precommit`.

```mermaid
graph LR
  A["Start and find Agents"] --> C["Check the owner workflow"]
  B["Review and test Agents"] --> C
```

## Ideas for the next milestones

- Save test inputs and expected results as named examples. Run them together
  before the owner applies a revision.
- Show which revision the live Agent uses. Give the owner a preview of the
  change, an apply action, and a fast way to restore the prior revision.
- Let the Operator ask one focused question when an input or output is unclear.
  Carry the answers into the draft and the initial test.
- Continue interrupted work from a saved draft, test, or reply. Show where it
  stopped and which action can start it again.
- Let the owner copy an Agent definition and its tests into a project or load
  them into a different Jidoka instance. Show which models and capabilities
  it requires before it runs.
- Test the flow with new users. Measure time to the first useful reply and
  count how many times the owner changes views to repair a failed test.
