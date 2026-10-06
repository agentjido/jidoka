defmodule Jidoka.Agents.Legacy.AgentEvent do
  @moduledoc false

  use Ecto.Schema

  import Ecto.Changeset

  @required_fields ~w(subject_type subject_id subject_version event_type event_version data)a

  schema "jidoka_agent_events" do
    field :subject_type, :string
    field :subject_id, :string
    field :subject_version, :integer
    field :event_type, :string
    field :event_version, :integer, default: 1
    field :data, :map
    field :metadata, :map, default: %{}

    timestamps(type: :utc_datetime_usec, updated_at: false)
  end

  @type t :: %__MODULE__{}

  @spec changeset(map()) :: Ecto.Changeset.t()
  def changeset(attrs) when is_map(attrs) do
    %__MODULE__{}
    |> cast(attrs, @required_fields ++ [:metadata])
    |> validate_required(@required_fields ++ [:metadata])
    |> validate_number(:subject_version, greater_than: 0)
    |> validate_number(:event_version, greater_than: 0)
    |> unique_constraint(:subject_version,
      name: :jidoka_agent_events_subject_version_index
    )
  end
end
