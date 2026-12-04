defmodule Jidoka.Chat.SummariesTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Chat.Message
  alias Jidoka.Chat.{Domain, Room, RoomMessage, Summaries, Summary}

  @room "review"
  @opts [domain: Domain, authorize?: false]

  test "carries forward the original sequence and increments the revision" do
    previous = %Summary{first_sequence: 1, last_sequence: 2, revision: 1, text: "Prior"}
    messages = [post(3), post(4)]

    expect(Ash, :read_one, fn query, @opts ->
      assert %Ash.Query{resource: Summary, sort: [revision: :desc], limit: 1} = query
      {:ok, previous}
    end)

    sources(messages)
    transaction()

    expect(Ash, :create, fn Summary, attrs, [action: :create] ++ @opts ->
      assert attrs == %{
               first_sequence: 1,
               last_sequence: 4,
               revision: 2,
               room_id: @room,
               scope: "timeline",
               sources: %{"message_ids" => ["post-3", "post-4"]},
               text: "Current"
             }

      {:ok, struct!(Summary, attrs)}
    end)

    assert {:ok,
            %{
              revision: 2,
              first_sequence: 1,
              last_sequence: 4,
              text: "Current",
              sources: %{"message_ids" => ["post-3", "post-4"]}
            }} = Summaries.save(@room, nil, 1, ["post-3", "post-4"], "Current")
  end

  test "rejects a stale revision, a different source order, and invalid text" do
    for {revision, ids, expected} <- [
          {1, ["post-1", "post-2"], :summary_conflict},
          {0, ["post-2", "post-1"], :invalid_chat_summary}
        ] do
      transaction()
      expect(Ash, :read_one, fn %Ash.Query{resource: Summary}, @opts -> {:ok, nil} end)
      sources([post(1), post(2)])
      assert {:error, ^expected} = Summaries.save(@room, nil, revision, ids, "Notes")
    end

    transaction()
    assert {:error, :invalid_chat_summary} = Summaries.save(@room, nil, 0, [], "bad" <> <<0>>)
    assert {:error, :invalid_chat_summary} = Summaries.save(@room, nil, 0, [], "")
    assert {:error, :invalid_chat_summary} = Summaries.batch(@room, :not_a_thread)
  end

  test "refreshes a full old batch and removes samples with repeated text" do
    messages = for sequence <- 1..20, do: post(sequence, if(sequence > 18, do: "Repeated"))
    expect(Ash, :read_one, 2, fn %Ash.Query{resource: Summary}, @opts -> {:ok, nil} end)
    expect(Ash, :read, 2, fn %Ash.Query{resource: RoomMessage}, @opts -> {:ok, messages} end)
    transaction()

    expect(Ash, :create, fn Summary, attrs, _opts ->
      assert attrs.text == "Message 1 — Post 1\nMessage 19 — Repeated"
      assert attrs.first_sequence == 1
      assert attrs.last_sequence == 20
      assert attrs.sources["message_ids"] == Enum.map(messages, & &1.id)
      {:ok, struct!(Summary, attrs)}
    end)

    assert {:ok, %{revision: 1}} = Summaries.refresh_before(@room, "timeline", 21)

    expect(Ash, :read_one, fn %Ash.Query{resource: Summary}, @opts -> {:ok, nil} end)
    sources(messages)
    assert :ok = Summaries.refresh_before(@room, "timeline", 20)
  end

  test "reads only a summary completed before the requested boundary" do
    expect(Ash, :read_one, fn %Ash.Query{resource: Summary, filter: filter}, @opts ->
      assert inspect(filter) =~ ~s(scope == "thread:root")
      assert inspect(filter) =~ ~r/last_sequence < (?:\e\[\d+m)?3/
      {:ok, nil}
    end)

    assert {:ok, nil} = Summaries.latest(@room, "root", 3)

    expect(Ash, :read_one, fn %Ash.Query{resource: Summary}, @opts ->
      {:error, :storage_unavailable}
    end)

    assert {:error, :chat_storage_error} = Summaries.batch(@room, nil)
  end

  defp sources(messages) do
    expect(Ash, :read, fn %Ash.Query{resource: RoomMessage, limit: 20}, @opts ->
      {:ok, messages}
    end)
  end

  defp transaction do
    expect(Ash, :transact, fn resources, body ->
      assert resources == [Room]

      case body.() do
        {:ok, _result} = ok -> {:ok, ok}
        {:error, _reason} = error -> error
      end
    end)
  end

  defp post(sequence, text \\ nil) do
    id = "post-#{sequence}"

    msg =
      Message.new(%{
        id: id,
        room_id: @room,
        actor: %{kind: :human, id: "owner"},
        content: text || "Post #{sequence}"
      })

    %RoomMessage{
      id: id,
      room_id: @room,
      sequence: sequence,
      occurred_at_ms: sequence,
      payload: Message.to_map(msg)
    }
  end
end
