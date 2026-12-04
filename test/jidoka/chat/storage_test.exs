defmodule Jidoka.Chat.StorageTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Chat.Message
  alias Jidoka.Chat.{Domain, RoomMessage, Storage}

  @room "review"
  @opts [domain: Domain, authorize?: false, not_found_error?: false]

  test "translates stored payloads to Chat messages and preserves an absent message" do
    message = message("post-1", "First")

    expect(Ash, :get, fn RoomMessage, "post-1", @opts ->
      {:ok, %RoomMessage{payload: Message.to_map(message)}}
    end)

    assert {:ok, ^message} = Storage.get_message(Domain, "post-1")

    expect(Ash, :get, fn RoomMessage, "missing", @opts -> {:ok, nil} end)
    assert {:ok, nil} = Storage.get_message(Domain, "missing")

    expect(Ash, :get, fn RoomMessage, "post-1", @opts -> {:error, :database_unavailable} end)
    assert {:error, :chat_storage_error} = Storage.get_message(Domain, "post-1")
    assert {:error, :invalid_message_id} = Storage.get_message(Domain, "")
  end

  test "lists Chat messages in transcript order and forwards a requested limit" do
    first = message("post-1", "First")
    second = message("post-2", "Second")

    expect(Ash, :read, fn query, opts ->
      assert %Ash.Query{resource: RoomMessage, limit: 2, sort: [sequence: :asc, id: :asc]} = query
      assert opts == [domain: Domain, authorize?: false]

      {:ok, Enum.map([first, second], &%RoomMessage{payload: Message.to_map(&1)})}
    end)

    assert {:ok, [^first, ^second]} = Storage.list_messages(Domain, @room, limit: 2)

    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage, limit: nil}, _opts ->
      {:error, :database_unavailable}
    end)

    assert {:error, :chat_storage_error} = Storage.list_messages(Domain, @room)
    assert {:error, :invalid_limit} = Storage.list_messages(Domain, @room, limit: 0)
    assert {:error, :invalid_options} = Storage.list_messages(Domain, "", [])
  end

  test "returns a prior append for the same payload and rejects a different payload with the same ID" do
    original = message("post-1", "Original")
    changed = message("post-1", "Changed")
    record = %RoomMessage{payload: Message.to_map(original)}

    expect(Ash, :get, 2, fn RoomMessage, "post-1", @opts -> {:ok, record} end)

    assert {:ok, ^original} = Storage.append_message(Domain, original)
    assert {:error, :message_conflict} = Storage.append_message(Domain, changed)
    assert {:error, :invalid_message} = Storage.append_message(Domain, %{})
  end

  defp message(id, text) do
    Message.new(%{
      id: id,
      room_id: @room,
      actor: %{kind: :human, id: "owner"},
      content: text
    })
  end
end
