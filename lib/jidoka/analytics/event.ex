defmodule Jidoka.Analytics.Event do
  @moduledoc "A validated product event that is safe for an analytics reporter."

  @enforce_keys [:name, :schema_version, :installation_id, :occurred_at, :properties]
  defstruct [:name, :schema_version, :installation_id, :occurred_at, :properties]

  @type property_value :: atom() | boolean() | non_neg_integer() | String.t()

  @type t :: %__MODULE__{
          name: atom(),
          schema_version: pos_integer(),
          installation_id: String.t(),
          occurred_at: DateTime.t(),
          properties: %{optional(atom()) => property_value()}
        }
end
