defmodule Jidoka.Repo.Migrations.CreateAgentSpecs do
  use Ecto.Migration

  def change do
    create table(:agent_specs, primary_key: false) do
      add :id, :string, primary_key: true
      add :name, :string, null: false
      add :description, :text, null: false, default: ""
      add :definition, :map, null: false
      add :initial_state, :map, null: false, default: %{}
      add :enabled, :boolean, null: false, default: true
      add :activation, :string, null: false, default: "lazy"
      add :lock_version, :integer, null: false, default: 1

      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:agent_specs, :agent_specs_activation,
             check: "activation IN ('eager', 'lazy')"
           )

    create index(:agent_specs, [:enabled, :activation])
  end
end
