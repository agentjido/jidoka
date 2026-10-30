# Capability Library

`Jidoka.Capabilities` owns the system capability library. The library is the
complete inventory of trusted definitions that Jidoka can resolve. It is not
the capability list of one Agent.

Library entries have a stable ID, a positive version, and a kind. Current
kinds include Agents, Actions, Flows, Plugins, Skills, schemas, and atoms.
Actions, Flows, Plugins, and Skills can be assigned to an Agent. Other kinds
are available to authoring and runtime resolution.

`Jidoka.Capabilities.Catalog` is the typed executable registry behind the
library. It maps each ID and version to its trusted target. The public library
projection does not expose executable targets.

## Agent selection

An Agent definition can select library entries when it is instantiated:

```elixir
Jidoka.instantiate_agent("jidoka/agents/react", %{
  id: "researcher",
  capabilities: ["skills/web-browsing"]
})
```

Strings select the latest registered version. A stored or external reference
can select an exact version:

```elixir
%{"id" => "skills/web-browsing", "vsn" => 1}
```

Resolution produces the effective Agent definition:

- Actions and Flows become AI tools.
- Plugins add state, routes, and runtime behavior.
- Skills expand into other versioned library references.
- Duplicate resolved targets are removed in selection order.

The canonical Jido Agent definition stores the resolved Plugin and tool
references. It remains the durable runtime record. The source Skill reference
is an authoring input and is not a second stored source of truth.

## Web browsing

Jido Browser owns browser Action implementations, Plugin profiles, and their
contracts. Jidoka imports these definitions into the capability library.

The `skills/web-browsing` Skill selects the core Jido Browser Plugin and its
core Action profile. The resolver adds both parts to an AI Agent. This gives
the Agent browser state and routes, and it gives the model the corresponding
tools.

Installed, configured, and selected are separate states. A capability can be
in the library but still need a browser binary, credential, or other runtime
configuration before it can run.
