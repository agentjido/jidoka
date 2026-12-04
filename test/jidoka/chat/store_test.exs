defmodule Jidoka.Chat.StoreTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.Chat.{AgentBinding, Domain, Store}

  test "returns active room bindings in Agent order and preserves an empty result" do
    first = %AgentBinding{id: "1", room_id: "review", agent_id: "alpha", status: :active}
    second = %AgentBinding{id: "2", room_id: "review", agent_id: "beta", status: :active}

    expect(Ash, :read, fn query, opts ->
      assert %Ash.Query{resource: AgentBinding, sort: [agent_id: :asc, id: :asc]} = query
      assert opts == [domain: Domain, authorize?: false]
      {:ok, [first, second]}
    end)

    assert {:ok, [^first, ^second]} = Store.list_bindings("review")

    expect(Ash, :read, fn %Ash.Query{resource: AgentBinding}, _opts -> {:ok, []} end)
    assert {:ok, []} = Store.list_bindings("empty")
  end

  test "a missing or inactive binding does not authorize an Agent" do
    for {reply, expected} <- [
          {nil, false},
          {%AgentBinding{status: :inactive}, false},
          {%AgentBinding{status: :active}, true}
        ] do
      expect(Ash, :read_one, fn %Ash.Query{resource: AgentBinding}, opts ->
        assert opts == [domain: Domain, authorize?: false]
        {:ok, reply}
      end)

      assert {:ok, ^expected} = Store.active_agent?("review", "alpha")
    end
  end

  test "hides persistence errors on room access and listing" do
    expect(Ash, :read_one, fn %Ash.Query{resource: AgentBinding}, _opts ->
      {:error, :database_unavailable}
    end)

    expect(Ash, :read, fn %Ash.Query{resource: AgentBinding}, _opts ->
      {:error, :database_unavailable}
    end)

    assert {:error, :chat_storage_error} = Store.active_agent?("review", "alpha")
    assert {:error, :chat_storage_error} = Store.list_bindings("review")
  end
end
