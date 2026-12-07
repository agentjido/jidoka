defmodule Jidoka.Runtime.ChatRepliesUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.{Session, Signal}
  alias Jidoka.{Chat, Runtime}
  alias Jidoka.Runtime.ChatReplies

  @agent "reviewer"
  @room "room_review"
  @turn "reply_review"
  @session "chat-session:" <> @turn
  @packet %{"trigger" => %{"id" => "post-1", "text" => "Review this."}, "history" => []}

  test "distinguishes empty and unavailable queues and skips stale work" do
    expect(Chat, :reply_work, fn :next -> {:ok, nil} end)
    assert :idle = ChatReplies.process_next()

    expect(Chat, :reply_work, fn :next -> {:error, :chat_storage_error} end)
    assert :unavailable = ChatReplies.process_next()

    for work <- [
          work(:done),
          %{work(:pending) | retry_after: System.system_time(:millisecond) + 60_000}
        ] do
      next(work)
      assert :idle = ChatReplies.process_next()
    end
  end

  test "a notification replaces the recovery timer and stale timer messages cannot drain work" do
    expect(Chat, :reply_work, fn :next -> {:ok, nil} end)
    expect(Chat, :reply_work, fn :next_retry_at -> {:ok, nil} end)

    assert {:noreply, {recovery, stale, 60_000} = waiting} =
             ChatReplies.handle_continue(:drain, nil)

    assert {:noreply, {ready, current, 0} = scheduled} =
             ChatReplies.handle_info(:chat_reply_work_available, waiting)

    assert current != stale
    assert false == Process.read_timer(recovery)
    assert {:noreply, ^scheduled} = ChatReplies.handle_info(:chat_reply_work_available, scheduled)
    assert {:noreply, ^scheduled} = ChatReplies.handle_info({:drain, stale}, scheduled)
    assert_receive {:drain, ^current}
    assert false == Process.read_timer(ready)

    expect(Chat, :reply_work, fn :next -> {:ok, nil} end)

    expect(Chat, :reply_work, fn :next_retry_at ->
      {:ok, System.system_time(:millisecond) + 30_000}
    end)

    assert {:noreply, {timer, _token, delay}} =
             ChatReplies.handle_info({:drain, current}, scheduled)

    assert delay in 29_000..30_000
    assert Process.cancel_timer(timer) in 1..30_000
  end

  test "backs off after a queue or recovery read fails" do
    expect(Chat, :reply_work, fn :next -> {:error, :chat_storage_error} end)
    expect(Chat, :reply_work, fn :next -> {:ok, nil} end)
    expect(Chat, :reply_work, fn :next_retry_at -> {:error, :chat_storage_error} end)

    for _ <- 1..2 do
      assert {:noreply, {timer, _token, 5_000}} = ChatReplies.handle_continue(:drain, nil)
      assert Process.cancel_timer(timer) in 1..5_000
    end
  end

  test "a published reply acknowledges its Turn before it completes the work" do
    work = work(:published)
    next(work)

    expect(Runtime, :acknowledge_chat_turn, fn @agent, @turn ->
      send(self(), :acknowledged)
      :ok
    end)

    expect(Chat, :reply_work, fn {:complete, ^work} ->
      assert_received :acknowledged
      {:ok, %{work | status: :done}}
    end)

    assert :processed = ChatReplies.process_next()
  end

  test "a deferred reply retains its work and stores the specific retry reason" do
    pending = work(:pending)
    next(pending)
    expect(Chat, :reply_work, fn {:earlier?, ^pending} -> {:ok, true} end)
    expect(Chat, :reply_work, fn {:get, @turn} -> {:ok, pending} end)
    expect(Chat, :reply_work, fn {:defer, ^pending, :earlier_reply_pending} -> {:ok, pending} end)
    assert :retry = ChatReplies.process_next()

    published = work(:published)
    next(published)

    expect(Runtime, :acknowledge_chat_turn, fn @agent, @turn ->
      {:error, %{code: :checkpoint_busy}}
    end)

    expect(Chat, :reply_work, fn {:get, @turn} -> {:ok, %{published | status: :done}} end)
    assert :processed = ChatReplies.process_next()
  end

  test "prepares a new Session with the Chat context and publishes the Runtime's answer" do
    pending = %{work(:pending) | session_id: nil}
    prepared = work(:prepared)
    next(pending)
    expect(Chat, :reply_work, fn {:earlier?, ^pending} -> {:ok, false} end)
    room = room_for(@agent, 2)
    expect(Chat, :reply_work, fn {:previous, ^pending} -> {:ok, nil} end)
    expect(Chat, :reply_work, fn {:prepare, @turn, @session, nil} -> {:ok, prepared} end)
    expect(Runtime, :get_session, fn @session -> {:error, :session_not_found} end)

    expect(Runtime, :run_chat_turn, fn @agent, ^room, session, signal ->
      assert %Session{id: @session, thread: %{entries: []}} = session

      assert session.metadata == %{
               "chat_room_id" => @room,
               "chat_scope" => "timeline",
               "previous_session_id" => "prior-session"
             }

      assert %Signal{
               id: @turn,
               source: "/jidoka/chat",
               type: "jido.ai.request",
               data: %{input: [%{"type" => "text", "text" => input}], stream: false}
             } = signal

      assert String.ends_with?(input, Jason.encode!(@packet))
      {:ok, reply(%{"output" => "Reviewed."})}
    end)

    expect(Chat, :reply_work, fn {:publish, ^prepared, {:ok, "Reviewed."}} -> {:ok, prepared} end)
    assert :processed = ChatReplies.process_next()
  end

  test "uses the previous open Session until it reaches the entry limit" do
    for {number, expected} <- [{1, {"prior-session", nil}}, {64, {@session, "prior-session"}}] do
      pending = work(:pending)
      next(pending)
      expect(Chat, :reply_work, fn {:earlier?, ^pending} -> {:ok, false} end)
      room_for(@agent, 1)

      expect(Chat, :reply_work, fn {:previous, ^pending} ->
        {:ok, %{session_id: "prior-session"}}
      end)

      entries =
        for index <- 1..number, do: %{kind: :message, payload: %{"text" => to_string(index)}}

      session = Session.new(id: "prior-session") |> Session.append(entries)
      expect(Runtime, :get_session, fn "prior-session" -> {:ok, session} end)

      if number == 64 do
        expect(Runtime, :close_chat_session, fn @agent, ^session -> :ok end)
      end

      {id, previous_id} = expected
      published = %{pending | status: :published, session_id: nil}

      expect(Chat, :reply_work, fn {:prepare, @turn, ^id, ^previous_id} -> {:ok, published} end)
      expect(Chat, :reply_work, fn {:complete, ^published} -> {:ok, published} end)

      assert :processed = ChatReplies.process_next()
    end
  end

  test "explains an Operator Turn limit and handles an empty reply without publishing text" do
    for {agent, data, result} <- [
          {"operator", %{reason_code: :limits}, :limit_explanation},
          {"operator", %{"reason_code" => "limits"}, :limit_explanation},
          {@agent, %{}, {:error, :empty_chat_reply}}
        ] do
      prepared = %{work(:prepared) | agent_id: agent}
      next(prepared)
      room = room_for(agent, 1)
      session = Session.new(id: @session)
      expect(Runtime, :get_session, fn @session -> {:ok, session} end)

      expect(Runtime, :run_chat_turn, fn ^agent, ^room, ^session, signal ->
        if agent == "operator" do
          assert signal.data.limits.model_calls > 0
          assert signal.data.limits.tool_rounds > 0
          assert signal.data.limits.tool_calls > 0
        end

        {:ok, reply(data)}
      end)

      expect(Chat, :reply_work, fn {:publish, ^prepared, outcome} ->
        case result do
          :limit_explanation ->
            assert {:ok, text} = outcome
            assert text =~ "Turn limit"
            assert text =~ "Turn trace"

          _ ->
            assert outcome == result
        end

        {:ok, prepared}
      end)

      assert :processed = ChatReplies.process_next()
    end
  end

  test "uses Chat state to cancel a Turn or end work after membership is removed" do
    prepared = work(:prepared)

    for status <- [:pending, :prepared] do
      work = work(status)
      next(work)

      if status == :pending do
        expect(Chat, :reply_work, fn {:earlier?, ^work} -> {:ok, false} end)
      end

      expect(Chat, :get_room, fn {:agent, @agent}, @room -> {:error, :room_not_found} end)

      expect(Chat, :reply_work, fn {:publish, ^work, {:error, :membership_removed}} ->
        {:ok, work}
      end)

      assert :processed = ChatReplies.process_next()
    end

    next(prepared)
    room = room_for(@agent, 1)
    session = Session.new(id: @session)
    expect(Runtime, :get_session, fn @session -> {:ok, session} end)

    expect(Runtime, :run_chat_turn, fn @agent, ^room, ^session, _signal ->
      {:error, :turn_cancelled}
    end)

    expect(Chat, :reply_work, fn {:cancel, ^prepared} -> {:ok, %{prepared | status: :done}} end)
    assert :processed = ChatReplies.process_next()
  end

  defp next(work) do
    expect(Chat, :reply_work, fn :next -> {:ok, %{id: @turn, agent_id: work.agent_id}} end)
    expect(Chat, :reply_work, fn {:get, @turn} -> {:ok, work} end)
  end

  defp work(status) do
    %{
      id: @turn,
      agent_id: @agent,
      room_id: @room,
      status: status,
      retry_after: 0,
      session_id: @session,
      scope: "timeline",
      context: %{"packet" => @packet, "previous_session_id" => "prior-session"}
    }
  end

  defp room_for(agent, count) do
    room = %{id: @room, kind: :group}
    expect(Chat, :get_room, count, fn {:agent, ^agent}, @room -> {:ok, room} end)
    room
  end

  defp reply(data) do
    %{reply: Signal.new!("jido.ai.response", data, source: "/test")}
  end
end
