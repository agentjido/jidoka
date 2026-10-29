defmodule Jidoka.Capabilities do
  @moduledoc """
  Trusted capabilities that data-defined Actors can use.

  The public API delegates registry state, Action support, and Agent document
  conversion to focused modules.
  """

  alias Jidoka.Capabilities.{Actions, Codec, Registry}

  defdelegate revision(server \\ Registry), to: Registry
  defdelegate references(server \\ Registry), to: Registry
  defdelegate register(entries, server \\ Registry), to: Registry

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
