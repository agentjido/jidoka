defmodule Jidoka.Adapters.AgentLibrary.Memory do
  @moduledoc "An in-memory Agent library used by the first runtime spike."

  @behaviour Jidoka.Ports.AgentLibrary

  alias Jidoka.Adapters.Jido.Catalog
  alias Jidoka.AgentSpec

  @agents [
    %{identity: :alice, display_name: "Alice"},
    %{identity: :bob, display_name: "Bob"},
    %{identity: :charlie, display_name: "Charlie"}
  ]

  @impl true
  def list do
    Enum.reduce_while(@agents, {:ok, []}, fn attributes, {:ok, specs} ->
      case build_spec(attributes) do
        {:ok, spec} -> {:cont, {:ok, [spec | specs]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, specs} -> {:ok, Enum.reverse(specs)}
      error -> error
    end
  end

  defp build_spec(%{identity: identity, display_name: display_name}) do
    with {:ok, definition} <-
           Jido.Agent.new(%{
             name: String.downcase(display_name),
             description: "The data-defined #{display_name} Agent.",
             schema: Catalog.state_schema(),
             routes: [{"agent.greet", Jidoka.Actions.Greet}],
             metadata: %{"display_name" => display_name}
           }),
         {:ok, document} <- Jido.Agent.Codec.encode(definition, Catalog.registry()),
         {:ok, spec} <-
           AgentSpec.new(
             identity: identity,
             document: document,
             initial_state: %{display_name: display_name}
           ) do
      {:ok, spec}
    end
  end
end
