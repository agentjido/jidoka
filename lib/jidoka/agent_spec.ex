defmodule Jidoka.AgentSpec do
  @moduledoc "A stored Agent definition and its initial instance data."

  @enforce_keys [:identity, :document, :initial_state]
  defstruct [:identity, :document, :initial_state]

  @type t :: %__MODULE__{
          identity: atom(),
          document: map(),
          initial_state: map()
        }

  @doc "Builds one library entry from portable definition data."
  @spec new(map() | keyword()) :: {:ok, t()} | {:error, term()}
  def new(attrs) when is_list(attrs), do: attrs |> Map.new() |> new()

  def new(%{identity: identity, document: document, initial_state: initial_state})
      when is_atom(identity) and not is_nil(identity) and is_map(document) and
             is_map(initial_state) and not is_struct(initial_state) do
    {:ok, %__MODULE__{identity: identity, document: document, initial_state: initial_state}}
  end

  def new(_attrs), do: {:error, :invalid_agent_spec}
end
