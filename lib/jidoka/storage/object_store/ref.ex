defmodule Jidoka.Storage.ObjectStore.Ref do
  @moduledoc "A stable reference to immutable bytes in the Jidoka object store."

  @enforce_keys [:key, :digest, :size]
  defstruct [:key, :digest, :size]

  @type t :: %__MODULE__{
          key: String.t(),
          digest: String.t(),
          size: non_neg_integer()
        }
end
