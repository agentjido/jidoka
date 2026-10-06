defmodule Jidoka.Agents.StoreContractTest do
  use Jidoka.DataCase, async: false

  alias Jidoka.Agents.{Legacy.Agent, Store, StoredAgent}
  alias JidokaTest.AgentDocuments

  test "get and list return plain Agents in identity order" do
    insert_agent("bravo", true)
    insert_agent("alpha", false)

    assert {:ok, [%StoredAgent{id: "alpha"}, %StoredAgent{id: "bravo"}]} = Store.list()
    assert {:ok, %StoredAgent{id: "alpha", enabled: false}} = Store.get("alpha")
    assert {:error, :agent_not_found} = Store.get("missing")

    assert {:ok, [%StoredAgent{id: "bravo", enabled: true}]} = Store.enabled()
  end

  test "read failures do not expose Ash errors" do
    assert {:error, error} = Store.get("Not Valid")
    refute is_struct(error)
    assert error == :agent_not_found
  end

  defp insert_agent(id, enabled) do
    changeset =
      id
      |> AgentDocuments.greeter(String.capitalize(id))
      |> Agent.create_changeset(enabled: enabled, version: if(enabled, do: 2, else: 1))

    assert {:ok, %Agent{id: ^id}} = Repo.insert(changeset)
  end
end
