# Create, test, and improve an Agent in Operator Chat

> **Archived.** See the [plan index](README.md#archive) for current work and original scope.

The owner can describe a basic Jido Agent, approve its exact definition,
test a saved revision, and approve a correction in one private Operator
Chat. An isolated rerun keeps the original input and expected text. Both
results remain in the Chat after reload. The owner accepts the result.

The first milestone covers Agent identification, exact approval, stale
approval recovery, isolated tests, failure details, and same-input reruns.
Applying a saved revision to the live Agent remains a separate owner decision.

## Implementation order

| Task | Depends on | Check |
| --- | --- | --- |
| T1 Resolve Agents and approve exact revisions | Agent Chat and revision editor changes | Names that match several Agents return choices. A proposal preserves the exact changes. An approval against an old revision requires a new review. |
| T2 Store room-bound test results | Existing isolated test runner | A test appears in its own Chat only. Retry keeps the request ID. Rerun preserves the stored input and expected text in a new Session. |
| T3 Connect the Operator and Chat cards | T1, T2 | The owner can start a test, read a failure, ask the Operator for a proposal, and approve and rerun from Chat. |
| T4 Verify the owner flow | T3 | Verify the signed-in browser scenario and run the focused tests and `mix precommit`. |

```mermaid
graph LR
    A["Exact revisions and approval"] --> C["Operator and Chat cards"]
    B["Room-bound test outcomes"] --> C
    C --> D["Browser and automated checks"]
```

## Acceptance check

In the owner's Operator Chat, ask for Release Notes Reviewer and approve
revision 1. With revision 1 live, start an isolated test that fails. Ask the
Operator for a correction, approve revision 2, and rerun the original input.
Reload the Chat. Both results still show their input and outcome, and the
Agent still shows live revision 1. Try a stale approval and check that it
requires a new review before it can save.

## Later work

Start and resume with prompts, permitted actions, named and searchable Chats,
and a list of open work. Improve drafting with focused questions, edits in
conversation, cards linked to their requests, and trusted templates. Add
restore proposals and reusable test examples. Improve progress on reconnect,
links to evidence, note controls, and recovery from Operator model errors.
