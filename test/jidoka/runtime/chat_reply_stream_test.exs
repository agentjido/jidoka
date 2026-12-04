defmodule Jidoka.Runtime.ChatReplyStreamUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jido.Signal
  alias Jidoka.Chat
  alias Jidoka.Runtime.ChatReplyStream

  @moduletag :unit
  @room "room_review"
  @turn "reply_review"
  @stream "stream-1"

  test "publishes stream start, text, and discard to the work's owner and room" do
    {ChatReplyStream, opts} =
      ChatReplyStream.dispatch("owner", %{id: @turn, room_id: @room, trigger_id: "post-1"})

    for {signal, event} <- [
          {"started", {:start, @stream}},
          {"chunk", {:text, @stream, "Answer"}},
          {"failed", {:discard, @stream}},
          {"completed", {:discard, @stream}}
        ] do
      expect(Chat, :publish_reply_progress, fn "owner", @room, @turn, ^event -> :ok end)
      assert :ok = ChatReplyStream.deliver(stream_signal(signal), opts)
    end

    expect(Chat, :publish_reply_progress, fn "owner",
                                             @room,
                                             @turn,
                                             {:lua_call, "post-1", %{status: "running"}} ->
      :ok
    end)

    progress = Signal.new!("jidoka.operator.lua.progress", %{status: "running"}, source: "/test")
    assert :ok = ChatReplyStream.deliver(progress, opts)
  end

  test "keeps empty chunks, final completion, and unlinked Lua progress out of the live stream" do
    {ChatReplyStream, opts} =
      ChatReplyStream.dispatch("owner", %{id: @turn, room_id: @room, trigger_id: nil})

    reject(&Chat.publish_reply_progress/4)

    empty =
      Signal.new!(
        "jido.ai.model.stream.chunk",
        %{stream_id: @stream, chunk: %{type: :content, text: ""}},
        source: "/test"
      )

    completed =
      Signal.new!("jido.ai.model.stream.completed", %{stream_id: @stream, outcome: :stop},
        source: "/test"
      )

    progress = Signal.new!("jidoka.operator.lua.progress", %{status: "running"}, source: "/test")

    for signal <- [empty, completed, progress] do
      assert :ok = ChatReplyStream.deliver(signal, opts)
    end
  end

  defp stream_signal(stage) do
    Signal.new!(
      "jido.ai.model.stream." <> stage,
      %{stream_id: @stream, chunk: %{type: :content, text: "Answer"}, outcome: :tool_calls},
      source: "/test"
    )
  end
end
