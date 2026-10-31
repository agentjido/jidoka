defmodule Jidoka.Storage.ObjectStore.Ref do
  @moduledoc false

  @enforce_keys [:key, :digest, :size]
  defstruct [:key, :digest, :size]

  @type t :: %__MODULE__{
          key: String.t(),
          digest: String.t(),
          size: non_neg_integer()
        }
end
