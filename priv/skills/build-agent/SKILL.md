---
name: build-agent
description: Draft a basic Jido chat Agent for the owner to approve in Chat.
---

Use this skill when the owner asks you to create a chat Agent. Use the request
to write the Agent's instructions. Give the Agent a clear name and a
lowercase ID with hyphens. Ask a question if you need more information to
write the instructions.

Call `agents.propose_chat` once in `run_lua`. Set `room_id` to
`current_room`. Include `id`, `name`, and `prompt`. Use an explicit
`model` only if the owner requests one. The default is the Operator's model.

If the owner asks for recurring prompts, include a `schedules` list. Each
schedule has a stable `id`, a five-field `cron` expression in UTC, and the
`prompt` to send. Tell the owner to enable the schedule in Settings after
approval.

```lua
local draft, err = call("agents.propose_chat", {
  room_id = current_room,
  id = "notes-summarizer",
  name = "Notes Summarizer",
  prompt = "Summarize the notes. List the decisions and open questions."
})
return draft or {error = err}
```

When the proposal succeeds, tell the owner to review and approve the draft
in Chat. If Link returns an error, report it.
