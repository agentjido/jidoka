defmodule Jidoka.Chat.TurnHistoryTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.Chat
  alias Jidoka.Chat.Rooms
  alias Jidoka.Storage

  @room "room_history"
  @owner "owner"
  @operator {:agent, "operator"}
  @config %{id: @room, owner_user_id: @owner}
  @search %{"terms" => " result "}
  @read %{"session_id" => "session"}

  test "the owner can select an Agent and the Operator can read only its own history" do
    expect(Rooms, :get, fn @room, "human:" <> @owner -> {:ok, @config} end)

    expect(Storage, :search_turn_history, fn
      %{room_id: @room, agent_id: "researcher"}, %{terms: "result", limit: 5, offset: 0} ->
        {:ok, %{entries: [], next_offset: nil}}
    end)

    assert {:ok, %{entries: []}} =
             Jidoka.search_turn_history(@owner, @room, Map.put(@search, "agent_id", "researcher"))

    expect(Rooms, :get, 2, fn @room, "agent:operator" -> {:ok, @config} end)

    expect(Storage, :read_turn_history, fn
      %{room_id: @room, agent_id: "operator"},
      %{session_id: "session", limit: 5, from_sequence: 0, text_offset: 0} ->
        {:ok, %{entries: [], next_sequence: nil}}
    end)

    assert {:ok, %{entries: []}} = Jidoka.read_turn_history(@operator, @room, @read)

    assert {:error, :forbidden} =
             Jidoka.read_turn_history(@operator, @room, Map.put(@read, "agent_id", "researcher"))
  end

  test "rejects invalid query parameters and inaccessible rooms" do
    reject(&Storage.search_turn_history/2)
    reject(&Storage.read_turn_history/2)

    for {operation, inputs} <- [
          {&Jidoka.search_turn_history/3,
           [nil, %{"terms" => "   "}, Map.put(@search, "limit", 11)]},
          {&Jidoka.read_turn_history/3, [nil, %{}, Map.put(@read, "text_offset", -1)]}
        ],
        input <- inputs do
      assert {:error, :invalid_turn_history_query} = operation.(@owner, @room, input)
    end

    assert {:error, :invalid_turn_history_query} = Jidoka.read_turn_history(@owner, "", @read)
    assert {:error, :forbidden} = Jidoka.read_turn_history(:unknown, @room, @read)

    expect(Rooms, :get, fn @room, "human:member" -> {:ok, @config} end)
    assert {:error, :forbidden} = Jidoka.search_turn_history("member", @room, @search)

    expect(Rooms, :get, fn @room, "agent:operator" -> {:error, :room_not_found} end)
    assert {:error, :room_not_found} = Jidoka.search_turn_history(@operator, @room, @search)
  end

  test "selects due work and updates only the expected queue revision" do
    turn = %{id: "turn", pending_at: 10}

    expect(Jidoka.Storage.repo(), :all, fn %Ecto.Query{} = query, [log: false] ->
      assert [{12, _}] = query.limit.params
      assert Enum.any?(query.wheres, &match?([{10, _}], &1.params))
      [turn]
    end)

    expect(Jidoka.Storage.repo(), :update_all, fn query,
                                                  [set: [history_pending_at: nil]],
                                                  [log: false] ->
      assert [%Ecto.Query.BooleanExpr{params: [{"turn", _}, {10, _}]}] = query.wheres
      {1, nil}
    end)

    expect(Jidoka.Storage.repo(), :update_all, fn query,
                                                  [set: [history_pending_at: 0]],
                                                  [log: false] ->
      assert length(query.wheres) == 2
      {1, nil}
    end)

    assert {:ok, [^turn]} = Chat.turn_history_work({:pending, 10, 12})
    assert :ok = Chat.turn_history_work({:update, turn, nil})
    assert :ok = Chat.turn_history_work(:requeue)
  end

  test "reports queue outages to the history worker" do
    repo = Storage.repo()

    expect(repo, :all, fn _query, _opts ->
      raise DBConnection.ConnectionError, message: "queue unavailable"
    end)

    expect(repo, :update_all, fn _query, _changes, _opts ->
      raise DBConnection.ConnectionError, message: "queue unavailable"
    end)

    assert {:error, :history_unavailable} = Chat.turn_history_work({:pending, 10, 12})
    assert {:error, :history_unavailable} = Chat.turn_history_work(:requeue)
  end
end
