defmodule Jidoka.Capabilities do
  use Boundary, deps: [], exports: [Catalog, Manifest]

  @moduledoc """
  The library of trusted capabilities known to Jidoka.

  The library contains Agent definitions, Actions, Flows, Plugins, Skills, and
  their supporting contracts. Agent creation can select assignable entries and
  resolve them into one canonical Jido Agent definition.
  """

  alias Jidoka.Capabilities.{Actions, AgentDocuments, AgentToolSources, Catalog, Codec, Library}

  defdelegate references(server \\ Catalog), to: Catalog

  defdelegate library(server \\ Catalog), to: Library, as: :list
  defdelegate resolve(reference, server \\ Catalog), to: Library
  defdelegate describe_capability(reference, server \\ Catalog), to: Library, as: :describe
  defdelegate capability_readiness(reference, server \\ Catalog), to: Library, as: :readiness

  defdelegate put_agent_tool_sources(context, agent), to: AgentToolSources, as: :put

  defdelegate agent_definitions(server \\ Catalog), to: AgentDocuments, as: :list

  defdelegate instantiate_agent(definition_id, attrs, server \\ Catalog),
    to: AgentDocuments,
    as: :instantiate

  defdelegate entries(), to: Actions
  defdelegate describe(id), to: Actions
  defdelegate fetch(id), to: Actions
  defdelegate state_requirements(id), to: Actions
  defdelegate normalize_defaults(id, defaults), to: Actions
  defdelegate normalize_input(id, input, defaults), to: Actions
  defdelegate test_run(reference, input, state, opts \\ []), to: Actions

  defdelegate decode_agent(document, server \\ Catalog), to: Codec
  defdelegate encode_agent(definition, server \\ Catalog), to: Codec
  defdelegate operation(route), to: Codec
  defdelegate normalize_agent_input(definition, signal_type, input), to: Codec
  defdelegate json_schema(definition), to: Codec

  @doc false
  defdelegate action_test_supervisor_child_spec(), to: Actions, as: :test_supervisor_child_spec
end
