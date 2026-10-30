# Capability Library

`Jidoka.Capabilities` owns the system capability library. The library is the
complete inventory of trusted definitions that Jidoka can resolve. It is not
the capability list of one Agent.

Library entries have a stable ID, a positive version, and a kind. Current
kinds include Agents, Actions, Flows, Plugins, Skills, profiles, schemas, and
atoms. Actions, Flows, Plugins, Skills, and profiles can be assigned to an
Agent. Other kinds are available to authoring and runtime resolution.

`Jidoka.Capabilities.Catalog` is the typed executable registry behind the
library. It maps each ID and version to its trusted target. The public library
projection does not expose executable targets.

## Agent selection

An Agent definition can select library entries when it is instantiated:

```elixir
Jidoka.instantiate_agent("jidoka/agents/react", %{
  id: "researcher",
  capabilities: ["profiles/web-browsing"]
})
```

Strings select the latest registered version. A stored or external reference
can select an exact version:

```elixir
%{"id" => "profiles/web-browsing", "vsn" => 1}
```

Resolution produces the effective Agent definition:

- Actions and Flows become AI tools.
- Plugins add state, routes, and runtime behavior.
- Skills select trusted `SKILL.md` instructions for the Jido AI `load_skill`
  tool. They do not grant Actions or Plugins.
- Profiles expand into other versioned library references.
- Duplicate resolved targets are removed in selection order.

The canonical Jido Agent definition stores the resolved Plugin and tool
references. Its metadata stores the selected Skill references. It remains the
durable runtime record. The Agent execution boundary reads this metadata and
supplies the selected Skills through the trusted Jido AI tool-source context.

## Web browsing

Jido Browser owns browser Action implementations, Plugin profiles, and their
contracts. Jidoka imports these definitions into the capability library.

The `skills/web-browsing` entry is the packaged
`priv/skills/web-browsing/SKILL.md` file. It gives the model browsing
instructions through Jido AI. It does not add browser tools.

The `profiles/web-browsing` profile selects that Skill, the core Jido Browser
Plugin, and the core Browser Actions. Use the profile for a complete browsing
Agent. Select the Skill by itself only when another capability already supplies
the required tools.

Installed, configured, and selected are separate states. A capability can be
in the library but still need a browser binary, credential, or other runtime
configuration before it can run.
