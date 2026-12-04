defmodule JidokaLinkTest.ACPHandlerTest do
  use ExUnit.Case, async: false

  import Mimic, only: [verify_on_exit!: 1]

  alias Arbor.ACP.Agent
  alias Jido.Signal
  alias JidokaLink.ACP.Handler

  @moduletag :unit
  @agent "desk"
  @room "room_acp"
  @turn "reply_acp"
  @target %{"room_id" => @room, "agent_id" => @agent, "turn_id" => @turn}
  @prompt [%{"type" => "text", "text" => "first"}, %{"type" => "text", "text" => "second"}]
  @subscription "sub_acp"

  setup :verify_on_exit!

  setup do
    Mimic.copy(Agent)
    tasks = start_supervised!(Task.Supervisor)
    %{tasks: tasks, context: %{agent: self(), prompt_id: "prompt-acp"}}
  end

  test "rejects an unknown session or non-text input before queuing a turn", %{
    tasks: tasks,
    context: context
  } do
    request = fn
      %Signal{type: "jidoka.link.command.chat.start", data: %{"agent_id" => @agent}} ->
        reply(%{"room_id" => @room})

      signal ->
        flunk("unexpected Link request: #{signal.type}")
    end

    state = init(tasks, request)

    assert {:error, %{"code" => -32_602, "message" => "Client MCP servers are not supported"},
            ^state} =
             Handler.handle_new_session(%{"mcpServers" => [%{}]}, context, state)

    assert {:error, %{"code" => -32_602, "message" => "Unknown session"}, ^state} =
             Handler.handle_prompt("unknown", @prompt, context, state)

    assert {:ok, @room, state} = Handler.handle_new_session(%{}, context, state)

    for blocks <- [[], [%{"type" => "image"}], [%{"type" => "text", "text" => 1}]] do
      assert {:error, %{"code" => -32_602, "message" => "Only text prompts are supported"},
              ^state} =
               Handler.handle_prompt(@room, blocks, context, state)
    end

    assert {:noreply, ^state} = Handler.handle_cancel(@room, context, state)
  end

  test "preserves Link errors when opening a session or submitting a prompt", %{
    tasks: tasks,
    context: context
  } do
    fail = fn _signal -> reply_error("agent_not_found") end
    state = init(tasks, fail)

    assert {:error, %{"code" => -32_603, "message" => "Link request failed (agent_not_found)"},
            ^state} =
             Handler.handle_new_session(%{}, context, state)

    request = fn
      %Signal{type: "jidoka.link.command.chat.start"} -> reply(%{"room_id" => @room})
      %Signal{type: "jidoka.link.command.chat.prompt"} -> reply_error("message_conflict")
    end

    assert {:ok, @room, state} = Handler.handle_new_session(%{}, context, init(tasks, request))

    assert {:error, %{"code" => -32_603, "message" => "Link request failed (message_conflict)"},
            ^state} =
             Handler.handle_prompt(@room, @prompt, context, state)
  end

  test "waits for a matching subscription event and emits the saved reply before completing", %{
    tasks: tasks,
    context: context
  } do
    observe_agent(context)
    observer = self()

    events = fn @target, wait ->
      stream = make_ref()

      request = fn
        %Signal{type: "jidoka.link.command.subscriptions.subscribe", data: data} ->
          assert data == %{
                   "target" => @agent,
                   "room_id" => @room,
                   "turn_id" => @turn,
                   "event" => "chat.turn.changed"
                 }

          reply(%{"subscription_id" => @subscription})

        %Signal{type: "jidoka.link.query.chat.turn", data: @target} ->
          case Process.get(:read_turn) do
            nil ->
              Process.put(:read_turn, true)
              send(self(), {:jidoka_link_event, stream, changed("unrelated")})
              send(observer, {:waiting_for_turn, self(), stream})
              reply(%{"status" => "pending"})

            true ->
              reply(%{"status" => "completed", "reply" => %{"text" => "Saved ACP reply"}})
          end

        %Signal{
          type: "jidoka.link.command.subscriptions.unsubscribe",
          data: %{"subscription_id" => @subscription}
        } ->
          send(observer, :unsubscribed)
          reply(%{})
      end

      wait.(request, stream, observer)
    end

    assert {:ok, @room, state} =
             Handler.handle_new_session(%{}, context, init(tasks, &request/1, events))

    assert {:noreply, _state} = Handler.handle_prompt(@room, @prompt, context, state)

    assert_receive {:waiting_for_turn, waiter, stream}
    refute_received {:finished, _, _}
    send(waiter, {:jidoka_link_event, stream, changed(@subscription)})

    assert_receive :unsubscribed
    assert_receive {:message, @room, "Saved ACP reply"}
    assert_receive {:finished, "prompt-acp", "end_turn"}
  end

  test "cancels only the active prompt and finishes after reading the saved cancellation", %{
    tasks: tasks,
    context: context
  } do
    observe_agent(context)

    request = fn
      %Signal{type: "jidoka.link.command.chat.cancel", data: @target} ->
        send(self(), :cancel_requested)
        reply(%{})

      signal ->
        request(signal)
    end

    observer = self()

    events = fn @target, wait ->
      send(observer, {:waiting, self()})

      receive do
        :cancel_saved -> wait_for_outcome(wait, observer, %{"status" => "cancelled"})
      end
    end

    assert {:ok, @room, state} =
             Handler.handle_new_session(%{}, context, init(tasks, request, events))

    assert {:noreply, state} = Handler.handle_prompt(@room, @prompt, context, state)
    assert_receive {:waiting, waiter}

    assert {:noreply, ^state} =
             Handler.handle_cancel(@room, %{context | prompt_id: "old-prompt"}, state)

    refute_received :cancel_requested
    assert {:noreply, ^state} = Handler.handle_cancel(@room, context, state)
    assert_received :cancel_requested
    refute_received {:finished, _, _}

    send(waiter, :cancel_saved)
    assert_receive {:finished, "prompt-acp", "cancelled"}
    refute_received {:message, _, _}
  end

  test "reports a failed or unavailable Turn without passing backend details to the client", %{
    tasks: tasks,
    context: context
  } do
    observe_agent(context)
    observer = self()

    for outcome <- [
          %{"status" => "failed", "error" => %{"code" => "private-code"}},
          :disconnected
        ] do
      events = fn @target, wait -> wait_for_outcome(wait, observer, outcome) end

      assert {:ok, @room, state} =
               Handler.handle_new_session(%{}, context, init(tasks, &request/1, events))

      assert {:noreply, _state} = Handler.handle_prompt(@room, @prompt, context, state)
      assert_receive {:message, @room, "Jidoka could not complete this turn."}
      assert_receive {:finished, "prompt-acp", "end_turn"}
    end
  end

  defp observe_agent(%{agent: observer}) do
    Mimic.set_mimic_global()

    Mimic.stub(Agent, :agent_message, fn ^observer, room, text ->
      send(observer, {:message, room, text})
      :ok
    end)

    Mimic.stub(Agent, :finish_prompt, fn ^observer, prompt, reason ->
      send(observer, {:finished, prompt, reason})
      :ok
    end)
  end

  defp wait_for_outcome(wait, observer, outcome) do
    request = fn
      %Signal{type: "jidoka.link.command.subscriptions.subscribe"} ->
        reply(%{"subscription_id" => @subscription})

      %Signal{type: "jidoka.link.query.chat.turn", data: @target} ->
        if outcome == :disconnected, do: {:error, :link_disconnected}, else: reply(outcome)

      %Signal{
        type: "jidoka.link.command.subscriptions.unsubscribe",
        data: %{"subscription_id" => @subscription}
      } ->
        reply(%{})
    end

    wait.(request, make_ref(), observer)
  end

  defp init(tasks, request, events \\ fn _, _ -> flunk("unexpected Turn wait") end) do
    {:ok, state} = Handler.init(agent_id: @agent, request: request, events: events, tasks: tasks)
    state
  end

  defp request(%Signal{type: "jidoka.link.command.chat.start", data: %{"agent_id" => @agent}}),
    do: reply(%{"room_id" => @room})

  defp request(%Signal{type: "jidoka.link.command.chat.prompt", data: data}) do
    assert %{
             "agent_id" => @agent,
             "room_id" => @room,
             "text" => "first\nsecond",
             "retry_key" => key
           } = data

    assert is_binary(key) and key != ""
    reply(%{"turn_id" => @turn})
  end

  defp reply(result),
    do:
      {:ok,
       Signal.new!("jidoka.link.reply", %{"status" => "ok", "result" => result},
         source: "/link-fixture"
       )}

  defp reply_error(code),
    do:
      {:ok,
       Signal.new!("jidoka.link.reply", %{"status" => "error", "error" => %{"code" => code}},
         source: "/link-fixture"
       )}

  defp changed(id) do
    Signal.new!("jidoka.link.event.chat.turn.changed", %{"subscription_id" => id},
      source: "/link-fixture"
    )
  end
end
