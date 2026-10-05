defmodule Jidoka.Agents.Lowering do
  @moduledoc """
  The result of lowering one Jidoka document into Jido runtime data.

  The canonical product document remains the durable source. The Jido
  definition and initial state are derived and can be rebuilt.
  """

  alias Jido.Agent

  @enforce_keys [:id, :document, :jido_definition, :initial_state]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          document: map(),
          jido_definition: Agent.definition(),
          initial_state: %{data: map()}
        }
end
