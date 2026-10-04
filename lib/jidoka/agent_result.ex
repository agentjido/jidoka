defmodule Jidoka.AgentResult do
  @moduledoc "A transport-neutral result from one Agent operation."

  @enforce_keys [:identity, :state, :revision]
  defstruct [:identity, :state, :revision]

  @type t :: %__MODULE__{
          identity: atom(),
          state: map(),
          revision: non_neg_integer()
        }
end
