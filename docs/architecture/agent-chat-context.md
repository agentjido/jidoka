# Context in a private Agent Chat

Select an Agent in **Chat** to open its **Main chat**. Send a message to get
that Agent's reply in the same transcript. Return to the main chat to continue
it. Select **Chats → New chat** for a different subject. Each chat has its
own transcript and reasoning Session history, even when it uses the same
Agent. The Agent can still use the tools and other resources in its definition.

As the chat grows, the Agent can miss a detail that you can still see in the
transcript. Use Chat search to find the exact text and paste it into a new
message.

## How Jidoka prepares a reply

1. **Save the message.** The Web Chat posts through `JidokaLink`. Jidoka saves
   the message in the room and queues one reply from the Agent. Chat displays
   the reply inline and stores its link to the original message.
2. **Update the room summary.** Before the reply runs, Jidoka Chat checks for
   a new batch of 20 timeline messages before the current message. In a flat
   private Chat this batch includes the top-level prompts. Assistant replies
   have thread links and stay in the transcript. The summary keeps up to
   500 UTF-8 bytes of the previous summary and up to 200 bytes each from the
   first and last two messages of the new batch. Jidoka saves the source IDs
   and the covered sequence range. This is a fixed excerpt rule. It uses no
   model call and can leave out important details.
3. **Build a context packet.** Jidoka includes the current message (up to
   4,000 UTF-8 bytes for a regular Agent or 16,000 for the Operator).
   It adds up to 20 earlier message excerpts, with up to 1,000 bytes per
   excerpt. The summary and excerpts share a 4,000-byte text budget. The
   packet can include earlier replies from the room. It marks omitted or
   truncated history and can include a cursor for older messages. These
   limits apply to message text. JSON, instructions, and other fields add size.
4. **Run Jido with a Session.** Jidoka sends the packet as a text part in a
   `jido.ai.request` and supplies the saved Jido Session for that Agent and chat.
   This format supports the bounded packet when it exceeds Jido's
   2,000-character limit for plain strings. Jido ReAct selects recent complete
   turns from the Session for each model call. Its
   default projection limits are 64 model messages and 200,000 encoded bytes.
   The projection keeps the newest turn even if it exceeds those limits.
   Earlier Session messages can still carry details omitted from the current
   packet until a projection or Session rollover leaves them out.
5. **Roll over the Session.** Before a new turn, Jidoka closes the previous
   Session when its Thread has at least 64 entries or its encoded size
   reaches 64,000 bytes. The replacement Session records the old Session ID
   and starts its model history with the new context packet. The room
   transcript and stored summaries stay available.

The provider measures its context window in tokens. Instructions, tools, and
attachments can add to the request size. If the provider rejects a request
for context size, the Chat can report a failed reply while keeping the
message. A later turn can succeed with less input.

In `lib/jidoka/chat/`, see `replies.ex`, `summaries.ex`, and `history.ex`
for turn preparation. In `lib/jidoka/runtime/`, see `chat_input.ex` for
request assembly and `chat_replies.ex` for Session rollover. Jido's
`Jido.AI.Thread.Projection` selects the messages for the model.

## Repair with scoped history

In the owner's private Operator Chat, **Ask Operator for a fix** uses the
bundled `improve-agent` skill. A prompt repair that needs an earlier owner
decision or an exact past result uses scoped history handoff by default.
The Operator searches the room and selects up to three exact entries.
Jidoka gives one repair Agent a new Session and the Operator's configured
model. Its initial request contains the objective, failed result, and base
prompt. One read-only tool gives it the selected evidence.

The repair Agent returns a prompt, the evidence Turn IDs, and a suggested
regression check. The Operator checks the proposal and submits it for owner
approval. If the handoff cannot use the evidence, the Operator can read
the entries in the current Turn. If it still lacks evidence, it asks the
owner for the source. Self-contained repairs use the current Turn.

## Run the long Chat example

```bash
mix test test/jidoka/agent_chat_context_test.exs
```

The test sends prompts and adds Agent notes to one private Chat. It runs
the reply worker until the Session rolls over. It captures each request at
the model boundary with a simulated provider. It checks that
an old detail can remain in the current Session after it leaves the room
packet. After a Session rollover, the sampled decision reaches the model
through the summary. The unsampled detail stays visible in the transcript
and is absent from that request. The test also checks that **New chat**
starts with empty history and that a simulated provider context rejection
leaves the original message available for a shorter follow-up.
