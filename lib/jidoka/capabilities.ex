defmodule Jidoka.Capabilities do
  use Boundary, deps: [], exports: [Catalog]

  @moduledoc """
  Trusted capabilities that data-defined Agents can use.

  The public API delegates Catalog state, Action support, and Agent document
  conversion to focused modules.
  """

  alias Jidoka.Capabilities.{Actions, AgentDocuments, Catalog, Codec}

  defdelegate revision(server \\ Catalog), to: Catalog
  defdelegate references(server \\ Catalog), to: Catalog
  defdelegate register(entries, server \\ Catalog), to: Catalog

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
  defdelegate test_run(id, input, state), to: Actions

  defdelegate decode_agent(document), to: Codec
  defdelegate encode_agent(definition), to: Codec
  defdelegate operation(route), to: Codec
  defdelegate normalize_agent_input(definition, signal_type, input), to: Codec
  defdelegate json_schema(definition), to: Codec
end
