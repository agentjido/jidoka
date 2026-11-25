---
name: build-agent
description: Create, start, and check a basic chat Agent through JidokaLink.
---

Use this skill when the owner asks you to create or start an Agent in a
private Operator chat. Use the Agent ID in the request. If the owner gives
only a name, make a lowercase ID with hyphens. Link must grant access to
that exact ID. If Link returns `forbidden`, report it and stop.

Use these operations with `run_lua`:

- `agents.create_chat` takes `id`, `name`, `prompt`, and an optional
  `model`. Omit `model` to use the Operator's configured model. Set the
  prompt to the work the new Agent must do. The result has `id` and
  `definition_version`.
- `agents.activate` takes `id` and `definition_version`. Use the version
  from the create result. The result gives the confirmed `residency`.
- `agents.status` takes `id` and does not start the Agent. It returns
  `saved_definition_version` and `residency`. An active result also reports
  the running `definition_version`.

For a create-and-start request, adapt this script:

```lua
local spec = {
  id = "notes-summarizer",
  name = "Notes Summarizer",
  prompt = "Summarize the notes the user gives you."
}

local saved, err = call("agents.create_chat", spec)
if not saved then
  return {id = spec.id, stage = "create", error = err}
end

local started, err = call("agents.activate", {
  id = saved.id, definition_version = saved.definition_version
})
if not started then
  return {id = saved.id, definition_version = saved.definition_version,
          stage = "activate", saved = true, error = err}
end
return started
```

If the owner asks you only to create the Agent, stop after the save. If the
owner asks you only to start it, read the saved revision with `agents.status`
and start that revision. If Link returns `agent_already_exists`, report the
conflict. If a call times out, check `agents.status` in a fresh Lua call.
If needed, repeat the same create request to confirm the definition before
you start it. Report the Agent ID, revision, and confirmed Runtime state.
