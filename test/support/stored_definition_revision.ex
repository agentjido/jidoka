defmodule JidokaTest.StoredDefinitionRevision do
  use Ecto.Schema

  @primary_key false
  schema "jidoka_agent_revision" do
    field :agent_id, :string, primary_key: true
    field :version, :integer, primary_key: true
    field :document, :map
    field :inserted_at, :utc_datetime_usec
  end
end
