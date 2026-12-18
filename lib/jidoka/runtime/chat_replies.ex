defmodule Jidoka.Runtime.ChatReplies do
  @moduledoc false

  use GenServer
  require Logger

  alias Jido.{Session, Signal}
  alias Jidoka.{Chat, Runtime}
  alias Jidoka.Runtime.{ChatInput, TurnTrace}

  @max_entries 64
  @max_session_bytes 64_000
  @operator_turn_limits %{model_calls: 25, tool_rounds: 24, tool_calls: 48}
  @limit_reply "I reached a Turn limit before I could finish this request. " <>
                 "Ask again with a narrower request, or check the Turn trace for the calls I made."
  @recovery_interval_ms 60_000
  @storage_retry_ms 5_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ok = TurnTrace.attach()
    :ok = Chat.subscribe_reply_work()
    {:ok, nil, {:continue, :drain}}
  end

  @impl true
  def terminate(_reason, _state), do: TurnTrace.detach()

  @impl true
  def handle_continue(:drain, nil), do: {:noreply, schedule(next_delay())}

  @impl true
  def handle_info(:chat_reply_work_available, {_timer, _token, 0} = state), do: {:noreply, state}

  def handle_info(:chat_reply_work_available, {timer, _token, _delay}) do
    Process.cancel_timer(timer)
    {:noreply, schedule(0)}
  end

  def handle_info({:drain, token}, {_timer, token, _delay}) do
    {:noreply, schedule(next_delay())}
  end

  def handle_info({:drain, _stale}, state), do: {:noreply, state}

  defp schedule(delay) do
    token = make_ref()
    {Process.send_after(self(), {:drain, token}, delay), token, delay}
  end

  defp next_delay do
    case process_next() do
      :processed -> 0
      :retry -> 0
      :idle -> recovery_delay()
      _unavailable -> @storage_retry_ms
    end
  end

  defp recovery_delay do
    # The timer also finds work if a writer stopped before it could broadcast.
    case Chat.reply_work(:next_retry_at) do
      {:ok, nil} ->
        @recovery_interval_ms

      {:ok, deadline} ->
        (deadline - System.system_time(:millisecond)) |> max(0) |> min(@recovery_interval_ms)

      {:error, _reason} ->
        @storage_retry_ms
    end
  end

  def process_next do
    case Chat.reply_work(:next) do
      {:ok, %{id: id, agent_id: agent_id}} ->
        :global.trans({{__MODULE__, agent_id}, self()}, fn -> process_locked(id, agent_id) end)

      {:ok, nil} ->
        :idle

      {:error, _reason} ->
        :unavailable
    end
  end

  defp process_locked(id, agent_id) do
    now = System.system_time(:millisecond)

    case Chat.reply_work({:get, id}) do
      {:ok, %{status: status, retry_after: retry_after} = work}
      when status != :done and retry_after <= now ->
        process_ready(work, agent_id)

      {:ok, _other} ->
        :idle

      {:error, _reason} ->
        :unavailable
    end
  end

  defp process_ready(work, agent_id) do
    case process_work(work) do
      {:ok, _work} ->
        :processed

      {:error, reason} ->
        Logger.debug(fn ->
          "Chat reply deferred for #{agent_id}: #{retry_reason(reason)}"
        end)

        defer_open_work(work, reason)
    end
  end

  defp defer_open_work(work, reason) do
    with {:ok, %{status: status} = current} when status != :done <-
           Chat.reply_work({:get, work.id}),
         {:ok, _deferred} <-
           Chat.reply_work({:defer, current, retry_category(reason)}) do
      :retry
    else
      {:ok, _closed} -> :processed
      {:error, _reason} -> :unavailable
    end
  end

  defp retry_reason(reason) when is_atom(reason), do: Atom.to_string(reason)

  defp retry_reason(%{code: :changed_reference, details: %{module: module}}) when is_atom(module),
    do: "changed_reference (#{inspect(module)})"

  defp retry_reason(%{type: type}) when is_atom(type), do: Atom.to_string(type)
  defp retry_reason(%{code: code}) when is_atom(code), do: Atom.to_string(code)
  defp retry_reason({tag, _detail}) when is_atom(tag), do: Atom.to_string(tag)
  defp retry_reason(_reason), do: "unknown"

  defp retry_category(reason) when is_atom(reason), do: reason
  defp retry_category(%{code: code}) when is_atom(code), do: code
  defp retry_category(%{type: type}) when is_atom(type), do: type
  defp retry_category({tag, _detail}) when is_atom(tag), do: tag
  defp retry_category(_reason), do: :unknown

  defp process_work(%{status: :published} = work) do
    with :ok <- acknowledge(work), do: Chat.reply_work({:complete, work})
  end

  defp process_work(%{status: :pending} = work) do
    with {:ok, false} <- Chat.reply_work({:earlier?, work}),
         {:ok, _room} <- Chat.get_room({:agent, work.agent_id}, work.room_id),
         {:ok, previous} <- Chat.reply_work({:previous, work}),
         {:ok, session_id, previous_id} <- choose_session(work, previous),
         {:ok, prepared} <- Chat.reply_work({:prepare, work.id, session_id, previous_id}) do
      process_work(prepared)
    else
      {:ok, true} ->
        {:error, :earlier_reply_pending}

      {:error, :room_not_found} ->
        Chat.reply_work({:publish, work, {:error, :membership_removed}})

      {:error, _reason} = error ->
        error
    end
  end

  defp process_work(%{status: :prepared} = work) do
    with {:ok, room} <- Chat.get_room({:agent, work.agent_id}, work.room_id),
         {:ok, session} <- load_session(work),
         {:ok, input} <- ChatInput.build(work, room),
         signal =
           Signal.new!(
             "jido.ai.request",
             request_data(work.agent_id, input),
             source: "/jidoka/chat",
             id: work.id
           ),
         {:ok, %{reply: %Signal{data: data}}} <-
           Runtime.run_chat_turn(work.agent_id, room, session, signal),
         {:ok, text} <- reply_text(data) do
      Chat.reply_work({:publish, work, {:ok, text}})
    else
      {:error, :turn_cancelled} ->
        Chat.reply_work({:cancel, work})

      {:error, :room_not_found} ->
        Chat.reply_work({:publish, work, {:error, :membership_removed}})

      {:error, reason}
      when reason in [
             :agent_not_found,
             :agent_definition_not_found,
             :chat_turn_failed,
             :invalid_session_result,
             :empty_chat_reply
           ] ->
        Chat.reply_work({:publish, work, {:error, reason}})

      {:error, _reason} = error ->
        error
    end
  end

  defp acknowledge(%{session_id: nil}), do: :ok

  defp acknowledge(work), do: Runtime.acknowledge_chat_turn(work.agent_id, work.id)

  defp choose_session(work, nil), do: {:ok, session_id(work), nil}

  defp choose_session(work, %{session_id: id}) do
    case Runtime.get_session(id) do
      {:ok, %Session{status: :closed}} ->
        {:ok, session_id(work), id}

      {:ok, %Session{} = session} ->
        reuse_or_close(work, id, session)

      {:error, _reason} = error ->
        error
    end
  end

  defp reuse_or_close(work, id, session) do
    if session.thread.rev < @max_entries and
         :erlang.external_size(Session.encode(session)) < @max_session_bytes do
      {:ok, id, nil}
    else
      with :ok <- Runtime.close_chat_session(work.agent_id, session) do
        {:ok, session_id(work), id}
      end
    end
  end

  defp load_session(work) do
    case Runtime.get_session(work.session_id) do
      {:ok, %Session{} = session} ->
        {:ok, session}

      {:error, :session_not_found} ->
        {:ok,
         Session.new(
           id: work.session_id,
           metadata: %{
             "chat_room_id" => work.room_id,
             "chat_scope" => work.scope,
             "previous_session_id" => work.context["previous_session_id"]
           }
         )}

      {:error, _reason} = error ->
        error
    end
  end

  defp session_id(work), do: "chat-session:" <> work.id

  defp request_data("operator", input),
    do: %{input: input, stream: false, limits: @operator_turn_limits}

  defp request_data(_agent, input), do: %{input: input, stream: false}

  defp reply_text(data) do
    case Map.get(data, :output, Map.get(data, "output")) do
      text when is_binary(text) and byte_size(text) in 1..16_000 ->
        {:ok, text}

      _other ->
        # A Turn that stops at a limit has no final text. Tell the room why.
        if Map.get(data, :reason_code, Map.get(data, "reason_code")) in [:limits, "limits"],
          do: {:ok, @limit_reply},
          else: {:error, :empty_chat_reply}
    end
  end
end
