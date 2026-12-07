defmodule JidokaLinkTest.TurnHistoryOperationsTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias JidokaTest.Integration.LinkClient
  alias Jido.Signal

  @caller {:human, "owner"}
  @room "room_history"
  @search "chat.turns.search"
  @read "chat.turns.read"

  test "publishes both queries and serializes entry fields and continuation cursors" do
    input = %{"room_id" => @room, "terms" => "finding"}

    Mimic.expect(Jidoka, :search_turn_history, fn @caller, @room, ^input ->
      {:ok, %{entries: [%{excerpt: "finding", sequence: 3}], next_offset: 2}}
    end)

    assert %{
             "status" => "ok",
             "result" => %{
               "entries" => [%{"excerpt" => "finding", "sequence" => 3}],
               "next_offset" => 2
             }
           } = query(@search, input)

    input = %{"room_id" => @room, "session_id" => "session", "from_sequence" => 3}

    Mimic.expect(Jidoka, :read_turn_history, fn @caller, @room, ^input ->
      {:ok, %{entries: [%{text: "finding", next_text_offset: nil}], next_sequence: nil}}
    end)

    assert %{
             "status" => "ok",
             "result" => %{"entries" => [%{"text" => "finding", "next_text_offset" => nil}]}
           } = query(@read, input)
  end

  test "returns public errors and checks the room grant before calling the application" do
    Mimic.reject(Jidoka, :search_turn_history, 3)
    input = %{"room_id" => @room, "terms" => "finding"}

    assert %{"status" => "error", "error" => %{"code" => "forbidden"}} =
             query(@search, input, [])

    input = %{"room_id" => @room, "session_id" => "session"}

    for {reason, code} <- [
          {:invalid_turn_history_query, "invalid_input"},
          {:forbidden, "forbidden"},
          {:room_not_found, "room_not_found"},
          {:history_unavailable, "history_unavailable"},
          {:unknown_error, "operation_failed"}
        ] do
      Mimic.expect(Jidoka, :read_turn_history, fn @caller, @room, ^input -> {:error, reason} end)
      assert %{"status" => "error", "error" => %{"code" => ^code}} = query(@read, input)
    end
  end

  defp query(operation, input, grants \\ nil) do
    grants = MapSet.new(grants || [{operation, @room}])

    request = LinkClient.signal("query", operation, input)

    assert {:ok, %Signal{data: data}} =
             JidokaLink.handle(%{principal: @caller, grants: grants}, request)

    data
  end
end
