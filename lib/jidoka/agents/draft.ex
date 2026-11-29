defmodule Jidoka.Agents.Draft do
  @moduledoc false
  use Ecto.Schema

  @type t :: %__MODULE__{
          id: String.t() | nil,
          owner_id: String.t() | nil,
          room_id: String.t() | nil,
          version: pos_integer(),
          document: map() | nil,
          proposal: map() | nil,
          approved: boolean(),
          inserted_at: DateTime.t() | nil
        }

  @primary_key {:id, :string, autogenerate: false}
  schema "jidoka_agent_drafts" do
    field :owner_id, :string
    field :room_id, :string
    field :version, :integer, default: 1
    field :document, :map
    field :proposal, :map
    field :approved, :boolean, default: false
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
