# Agent capability catalog

`Jidoka.Agents` owns the catalog. Use `Jidoka` to find a capability and add
its exact reference to an Agent definition. The catalog returns data that a
client can encode as JSON.

## Search and inspect

```elixir
query = %{"kind" => "plugin", "query" => "chat", "available" => true, "limit" => 5}

{:ok, page} = Jidoka.agent_authoring_options(query)
[item | _] = page.items

{:ok, capability} = Jidoka.capability(item["key"])
{:ok, readiness} = Jidoka.capability_readiness(item["key"])

if page.next_offset do
  Jidoka.agent_authoring_options(Map.put(query, "offset", page.next_offset))
end
```

Search accepts `query`, `kind`, `available`, `assignable_to_agent`, `limit`,
and `offset`. The default page size is 20 and the maximum is 100. Every word
in `query` must match the ID, label, description, or tags. Search ignores
case. Catalog entries have an exact key. Model entries have a model ID.
Availability reports whether the build has the dependency.

`capabilities/0` lists catalog entries. `actions/0` lists Actions.
`test_action/3` runs an Action only when a trusted catalog entry permits
workbench testing. This check uses in-memory input and state.

## Author from a prompt

Use these public operations as authoring tools.

| Operation | Input |
| --- | --- |
| Find choices | Search filters and page offset |
| Inspect a choice | Exact catalog key |
| Draft | String-keyed fields, including the Agent ID |
| Validate a document | A complete `jidoka.agent` document |
| Save | The canonical document from preview |
| Revise | The Agent ID, canonical document, and expected version |

```elixir
{:ok, draft} =
  Jidoka.preview_agent_definition({:new, %{
    "id" => "notes",
    "prompt" => "Summarize the notes supplied by the user.",
    "model" => "openai:gpt-5-mini",
    "plugins" => [
      %{
        "ref" => %{"id" => "jido.ai/agent", "vsn" => 1},
        "config" => %{
          "reasoning" => %{"id" => "jido.ai/reasoning/react", "vsn" => 1},
          "config" => %{},
          "tools" => []
        }
      }
    ]
  }})

{:ok, revision} = Jidoka.create_agent(draft.document)
```

A blank definition needs only an ID. A trusted package can supply an optional
template. Search with `%{"kind" => "agent"}` to find installed templates.
`plugins` accepts each provider's native Jido authoring data. For example,
Chat uses Jido's portable values for its adapter, connection name, rooms, and
commands. AI tools use exact Action or Flow references. Trusted Connect
integrations publish their generated Actions through the catalog. A definition
can reference a Connect Action in a direct route, an AI tool list, or a
Memory binding.

Register extensions through compile-time application configuration for
`Jidoka.Agents`. The `entries` list takes maps with `id`, `vsn`, `kind`,
`target`, `label`, and `description`. The `connect` list takes
`{connector_id, provider_module}` pairs. Only trusted build configuration can
register executable targets. Authors use the resulting string references.

The pinned Jido value codec supports portable Chat configuration. It
cannot encode credential tuples such as `{:env, "KEY"}` at this pin.
Use the Jido package contract when you add a portable credential format.
