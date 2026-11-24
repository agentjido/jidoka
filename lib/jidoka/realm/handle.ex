defmodule Jidoka.Realm.Handle do
  @moduledoc "A live host handle for a durable Realm."

  @enforce_keys [:id, :resource]
  defstruct [:id, :resource]

  @type t :: %__MODULE__{id: String.t(), resource: Jido.Realm.Host.t()}
end
