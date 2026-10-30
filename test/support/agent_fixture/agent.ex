defmodule JidokaTest.AgentFixture.Agent do
  @moduledoc false

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :string, autogenerate: false}
  schema "jidoka_agents" do
    field :name, :string
    field :description, :string, default: ""
    field :definition, :map
    field :initial_state, :map, default: %{}
    field :enabled, :boolean, default: false
    field :activation, Ecto.Enum, values: [:eager, :lazy], default: :lazy
    field :stream_version, :integer, default: 1
    field :definition_version, :integer, default: 1
    field :definition_status, Ecto.Enum, values: [:ready, :reset_pending], default: :ready

    timestamps(type: :utc_datetime_usec)
  end

  def create_changeset(attrs) do
    %__MODULE__{}
    |> cast(attrs, [
      :id,
      :name,
      :description,
      :definition,
      :initial_state,
      :enabled,
      :activation,
      :stream_version,
      :definition_version,
      :definition_status
    ])
    |> validate_required([
      :id,
      :name,
      :definition,
      :initial_state,
      :enabled,
      :activation,
      :stream_version,
      :definition_version,
      :definition_status
    ])
    |> unique_constraint(:id)
  end

  def enable_changeset(agent) do
    agent
    |> change(enabled: true, stream_version: agent.stream_version + 1)
    |> validate_number(:stream_version, greater_than: 1)
  end
end
