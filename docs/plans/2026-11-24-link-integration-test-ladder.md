# JidokaLink integration test ladder

Each rung proves one more thing an external client can do with Jidoka. A scenario sends published Jido Signals and checks replies, subscription events, and saved outcomes through Link. Use the ladder to select the next scenario and identify the smallest missing public contract.

## Test ladder

| Rung | Scenario and required proof | Status |
| --- | --- | --- |
| 0. Link contract | Discover only granted operations. Send a mixed batch and check reply order, correlation, and independent outcomes. Check that invalid envelopes, schema versions, and targets fail with the documented errors. | Covered by the Link contract suite. |
| 1. One Agent replies | Create and revise a definition, open a private Chat room, and prompt the Agent. Receive `chat.turn.changed`, reconnect, and read the same Turn and saved reply with `chat.turn`. | Runs over both transports with a fixture or a live model. |
| 2. Retry, cancel, and reconnect | Lose a connection after prompt acceptance and retry the same input. Get the same Turn ID and saved reply ID. Reject a changed prompt with the same retry key. Cancel queued and active Turns and read the saved outcomes after reconnect. | Link contract tests cover the main cases. The next step is retry after an actual WebSocket disconnect. |
| 3. Two callers and two rooms | Give two clients grants for the same Agent. Each gets its own room and result. A client that knows the other room and Turn IDs cannot read, cancel, or subscribe to that Turn. Unsubscribe one client and verify that the other still receives its own event. | Uses published operations. The WebSocket fixture needs support for multiple credentials on one listener. |
| 4. A useful multi-turn job | Give an Agent a known record to look up, then ask a follow-up in the same room. A fixture tool returns the record and captures calls. Check the tool arguments, the saved answer, and room isolation. Extend the job to an approval step when approval has a public contract. | Start with a read-only tool. Verify which Session state and tool effects the client can observe before adding an operation. |
| 5. Restart during accepted work | Accept a request, stop the Runtime at a controlled point, then restart on the same test database. Recover by the original ID. Check that the saved outcome appears once and that a controlled side effect occurs once. | Needs a restart fixture that preserves storage and a public receipt for each recovery point under test. See the [Runtime examples](2026-11-24-0703-runtime-example-rebuild-plan.md). |
| 6. Work arrives while an Agent is cold | Submit an Inbox Signal, respond to a pending wait, and test a due schedule in separate scenarios. Verify that a retry resolves to the same receipt, a response continues the original Turn, and a schedule starts a new Turn once. | Depends on the product contracts and their published Link operations. See the [Inbox and Runtime plan](2026-11-23-2103-runtime-inbox-cutover-plan.md). |
| 7. One Jidoka delegates to another | Use two independent instances and a scoped client credential. The receiving instance accepts a task, the sender loses its connection, and the sender recovers the same result by ID. Check that the credential cannot perform operations outside its grants. | Start with an A2A adapter test on one instance. Add the two-instance scenario when the sending and recovery paths exist. |
| 8. A fleet handles a burst | Submit a repeatable mix of work to several Agents. Block one Agent's queue and verify that the others still finish. Check accepted and final outcome counts after reconnect or restart. Measure latency and resident Agents as separate load results. | Needs the durable work contract from rungs 5 and 6. The Link batch limit is a request limit. Fleet runs can send multiple batches. |

The rungs describe increases in scope. Each scenario should use the fewest steps that prove its outcome. Start with rung 2, then add rung 3. Keep later rungs in this plan until each has a product outcome and a public way to check it.

## How to run and check a scenario

- Keep Signal contract and protocol translation tests in `test/jidoka_link`. Put product scenarios shared by both native transports in `test/integration`. A protocol adapter can run a small set of equivalent scenarios with the same expected outcomes.
- Use the offline fixture by default. Run selected model-dependent scenarios through `Jidoka.Inference` with a live model. For a model reply, check facts, required values, and effects. Use exact text only when the product requires that text. [Run the integration tests](../architecture/module-boundaries.md#dependency-direction)
- Use setup helpers to configure credentials, providers, and supervised processes. Use process monitors or barriers to control failure timing. Check product state through public replies, events, or a controlled external service that records the Agent's calls. Check internal storage and execution details in the tests for their owning modules.
- Use event IDs to select the event for the expected subscription and Turn. Subscribe before reading the current state, then read the durable outcome after the event. After reconnect, read by ID and subscribe again if the result is still pending.
- Keep restart, two-instance, and fleet runs separate from the default suite. Give those runs separate test databases and collect request, room, Turn, and reply IDs when a case fails.

## Next scenario

Test a client that loses its connection after `chat.prompt` returns a Turn
ID. Keep the worker stopped until the client reconnects, so the test controls
when execution starts.

1. Create and revise one Agent, open a room, and submit a prompt with a fixed retry key.
2. Close the connection. Open a new one and resend the prompt with a new Signal ID and the same retry key. Check that both replies have the same Turn ID.
3. Send different text with the same retry key. Check for `message_conflict`.
4. Subscribe to `chat.turn.changed` and confirm that `chat.turn` reports a pending Turn. Start the worker. When the event arrives, read the saved reply with `chat.turn`.
5. Replay the original prompt and read the Turn again. Check that the Turn ID and reply message ID still match. In the offline run, the provider fixture can also count calls to check that the retry did not invoke the model twice.
