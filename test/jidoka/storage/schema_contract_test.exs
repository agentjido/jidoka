defmodule Jidoka.Storage.SchemaContractTest do
  use ExUnit.Case, async: false

  alias Jido.Persistence.Store, as: PersistenceStore

  setup do
    repo = Jidoka.Storage.repo()
    :ok = Jidoka.StorageCase.setup_sandbox(%{async: false})
    {:ok, repo: repo}
  end

  test "the selected database keeps the table, index, ledger, and checkpoint contract", %{
    repo: repo
  } do
    assert {:ok, catalog} =
             Jidoka.Release.Schema.catalog(
               repo,
               &Ecto.Adapters.SQL.query/3,
               Jidoka.Storage.target()
             )

    assert :ok = Jidoka.Release.Schema.validate(catalog, Jidoka.Storage.target(), :current)

    key = <<0, 1, 2, 3>>
    value = <<255, 0, 7, 9>>
    persistence = Jidoka.Storage.checkpoint_adapter()

    assert :ok = PersistenceStore.compare_and_swap(persistence, key, :not_found, value)
    assert {:ok, ^value, {:token, token}} = PersistenceStore.read(persistence, key)

    next_value = <<255, 0, 8, 9>>

    assert :ok =
             PersistenceStore.compare_and_swap(persistence, key, {:token, token}, next_value)

    assert {:ok, ^next_value, {:token, _token}} = PersistenceStore.read(persistence, key)
  end

  test "the selected database rejects invalid revision versions", %{repo: repo} do
    assert {:error, _} =
             Ecto.Adapters.SQL.query(
               repo,
               """
               INSERT INTO jidoka_agent_revision
                 (agent_id, version, document, inserted_at)
               VALUES ('invalid', 0, '{}', CURRENT_TIMESTAMP)
               """,
               []
             )
  end
end
