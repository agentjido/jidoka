defmodule Jidoka.Agents.ReadChatHistoryUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.Agents.Actions.ReadChatHistory
  alias Jidoka.Chat

  @moduletag :unit
  @room "room_review"
  @agent "reviewer"

  test "scopes all history views to the active Agent's identity" do
    cursor = [limit: 7, before: "cursor", after: nil]

    params = %{
      room_id: @room,
      limit: 7,
      before: "cursor",
      message_id: "post-1",
      thread_id: "root",
      mine: true,
      terms: "notes"
    }

    for {view, query} <- [
          {:context, {:context, "post-1"}},
          {:thread, {:thread, "post-1", cursor}},
          {:threads, {:threads, [mine: true] ++ cursor}},
          {:window, {:window, "post-1", [limit: 7]}},
          {:timeline, {:timeline, cursor}},
          {:search, {:search, "notes", [thread_id: "root", before: "cursor", limit: 7]}},
          {:mentions, {:activity, :mentions, [thread_id: "root"] ++ cursor}}
        ] do
      result = %{view: view}
      expect(Chat, :read_history, fn {:agent, @agent}, @room, ^query -> {:ok, result} end)

      assert {:ok, ^result} =
               ReadChatHistory.run(Map.put(params, :view, view), %{agent_id: @agent})
    end
  end

  test "does not permit an anonymous or empty Agent identity" do
    assert {:error, :chat_agent_identity_required} = ReadChatHistory.run(%{room_id: @room}, %{})

    assert {:error, :chat_agent_identity_required} =
             ReadChatHistory.run(%{room_id: @room}, %{agent_id: ""})
  end
end
