defmodule JidokaLink.ACP.Handler do
  @moduledoc false

  @behaviour Arbor.ACP.Agent.Handler

  alias Arbor.ACP.Agent
  alias JidokaLink.Adapters.Chat

  @max_sessions 128
  @prompt_timeout 110_000

  @impl true
  def init(opts) do
    {:ok,
     %{
       target: %{"agent_id" => Keyword.fetch!(opts, :agent_id)},
       request: Keyword.fetch!(opts, :request),
       events: Keyword.fetch!(opts, :events),
       tasks: Keyword.fetch!(opts, :tasks),
       sessions: %{}
     }}
  end

  @impl true
  def handle_new_session(%{"mcpServers" => [_server | _]}, _context, state),
    do: {:error, invalid_params("Client MCP servers are not supported"), state}

  def handle_new_session(_params, _context, %{sessions: sessions} = state)
      when map_size(sessions) >= @max_sessions,
      do: {:error, failure("Session limit reached"), state}

  def handle_new_session(_params, _context, state) do
    case Chat.call(state.request, "start", state.target) do
      {:ok, %{"room_id" => room_id}} -> {:ok, room_id, put_in(state.sessions[room_id], nil)}
      {:error, code} -> {:error, failure(code), state}
    end
  end

  @impl true
  def handle_prompt(room_id, blocks, context, state) do
    with true <- Map.has_key?(state.sessions, room_id),
         {:ok, text} <- prompt_text(blocks),
         target = Map.put(state.target, "room_id", room_id),
         data = Map.merge(target, %{"text" => text, "retry_key" => Jido.Id.uuid7()}),
         {:ok, %{"turn_id" => id}} <- Chat.call(state.request, "prompt", data),
         turn = Map.put(target, "turn_id", id),
         {:ok, _task} <-
           Task.Supervisor.start_child(state.tasks, fn -> wait(state.events, turn, context) end) do
      {:noreply, put_in(state.sessions[room_id], {context.prompt_id, turn})}
    else
      false ->
        {:error, invalid_params("Unknown session"), state}

      {:error, :unsupported_content} ->
        {:error, invalid_params("Only text prompts are supported"), state}

      {:error, code} ->
        {:error, failure(code), state}
    end
  end

  @impl true
  def handle_cancel(room_id, %{prompt_id: prompt_id}, state) do
    case Map.get(state.sessions, room_id) do
      {^prompt_id, turn} -> Chat.call(state.request, "cancel", turn)
      _other -> :ok
    end

    # The waiter alone ends the RPC, using the outcome stored by Link.
    {:noreply, state}
  end

  defp prompt_text([_first | _] = blocks) do
    if Enum.all?(blocks, &match?(%{"type" => "text", "text" => text} when is_binary(text), &1)) do
      {:ok, Enum.map_join(blocks, "\n", & &1["text"])}
    else
      {:error, :unsupported_content}
    end
  end

  defp prompt_text(_blocks), do: {:error, :unsupported_content}

  defp wait(events, %{"room_id" => room_id} = turn, context) do
    case Chat.await(events, turn, @prompt_timeout) do
      {:ok, %{"status" => "completed", "reply" => %{"text" => text}}} ->
        Agent.agent_message(context.agent, room_id, text)
        Agent.finish_prompt(context.agent, context.prompt_id, "end_turn")

      {:ok, %{"status" => "cancelled"}} ->
        Agent.finish_prompt(context.agent, context.prompt_id, "cancelled")

      _failed ->
        Agent.agent_message(context.agent, room_id, "Jidoka could not complete this turn.")
        Agent.finish_prompt(context.agent, context.prompt_id, "end_turn")
    end
  end

  defp invalid_params(message), do: %{"code" => -32_602, "message" => message}
  defp failure(code), do: %{"code" => -32_603, "message" => "Link request failed (#{code})"}
end
