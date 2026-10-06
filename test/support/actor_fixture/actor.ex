defmodule JidokaTest.ActorFixture.Actor do
  @moduledoc false

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, :string, autogenerate: false}
  schema "jidoka_actors" do
    field :name, :string
    field :description, :string, default: ""
    field :definition, :map
    field :initial_state, :map, default: %{}
    field :enabled, :boolean, default: false
    field :activation, Ecto.Enum, values: [:eager, :lazy], default: :lazy
    field :version, :integer, default: 1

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
      :version
    ])
    |> validate_required([
      :id,
      :name,
      :definition,
      :initial_state,
      :enabled,
      :activation,
      :version
    ])
    |> unique_constraint(:id)
  end

  def enable_changeset(actor) do
    actor
    |> change(enabled: true, version: actor.version + 1)
    |> validate_number(:version, greater_than: 1)
  end
end
