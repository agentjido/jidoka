defmodule JidokaLink.ACP.WorkHandler do
  @moduledoc false
  # Runs each prompt as tracked work of one Agent or Agent instance. When the
  # work waits for a decision, the ACP client is asked for permission and its
  # answer becomes the decision.

  @behaviour Arbor.ACP.Agent.Handler

  alias Arbor.ACP.Agent
  alias Jido.Signal
  alias JidokaLink.Catalog

  @max_sessions 128
  @poll_ms 1_000
  # Jido closes a tool review after five minutes.
  @permission_ms 280_000
  @rejections ~w(deny reject no)

  @impl true
  def init(opts) do
    {:ok,
     %{
       agent_id: Keyword.fetch!(opts, :agent_id),
       request: Keyword.fetch!(opts, :request),
       tasks: Keyword.fetch!(opts, :tasks),
       poll_ms: Keyword.get(opts, :poll_ms, @poll_ms),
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
    id = "work_" <> Jido.Id.uuid7()
    {:ok, id, put_in(state.sessions[id], nil)}
  end

  @impl true
  def handle_prompt(session, blocks, context, state) do
    with true <- Map.has_key?(state.sessions, session),
         {:ok, text} <- prompt_text(blocks),
         request = %{
           "agent_id" => state.agent_id,
           "input" => text,
           "request_id" => Jido.Id.uuid7()
         },
         {:ok, %{"id" => id} = work} <- call(state, "work.submit", request),
         {:ok, _task} <-
           Task.Supervisor.start_child(state.tasks, fn ->
             follow(state, session, work, context)
           end) do
      {:noreply, put_in(state.sessions[session], {context.prompt_id, id})}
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
  def handle_cancel(session, %{prompt_id: prompt_id}, state) do
    case Map.get(state.sessions, session) do
      {^prompt_id, id} -> call(state, "work.cancel", work(state, id))
      _other -> :ok
    end

    # The follower ends the prompt when it reads the saved cancellation.
    {:noreply, state}
  end

  defp follow(state, session, %{"id" => id, "status" => status} = work, context) do
    case {status, work["result"]} do
      {"completed", %{"output" => text}} when is_binary(text) ->
        Agent.agent_message(context.agent, session, text)
        Agent.finish_prompt(context.agent, context.prompt_id, "end_turn")

      {"failed", %{"status" => "cancelled"}} ->
        Agent.finish_prompt(context.agent, context.prompt_id, "cancelled")

      {"waiting", _result} ->
        next(state, session, context, id, decide(state, session, id, context))

      {status, _result} when status in ["running", "reserved"] ->
        next(state, session, context, id, :wait)

      _failed ->
        fail(session, context)
    end
  end

  defp next(state, session, context, _id, {:ok, work}), do: follow(state, session, work, context)

  defp next(state, session, context, id, :wait) do
    receive do
    after
      state.poll_ms -> :ok
    end

    case call(state, "work.get", work(state, id)) do
      {:ok, work} -> follow(state, session, work, context)
      {:error, _code} -> fail(session, context)
    end
  end

  defp next(_state, session, context, _id, {:error, _code}), do: fail(session, context)

  # Ask the client about the decision of this work, then answer with its choice.
  defp decide(state, session, id, context) do
    with {:ok, %{"items" => items}} <- call(state, "decisions.list", %{}),
         %{} = listed <- Enum.find(items, &(&1["operation_id"] == id)),
         reference = Map.take(listed, ["agent_id", "wait_id", "revision"]),
         {:ok, %{"decision" => decision, "proposal" => proposal}} <-
           call(state, "decisions.get", reference) do
      case permission(context.agent, session, decision, proposal) do
        {:ok, choice} -> call(state, "decisions.answer", Map.put(reference, "choice", choice))
        :cancelled -> stop(state, id)
      end
    else
      # Another person may answer, or the wait is a timer.
      nil -> :wait
      {:error, "stale_decision"} -> :wait
      {:error, _code} = error -> error
    end
  end

  # The work may already be stopped. Then read what was saved.
  defp stop(state, id) do
    with {:error, _code} <- call(state, "work.cancel", work(state, id)), do: :wait
  end

  defp permission(agent, session, decision, proposal) do
    options =
      for choice <- decision["choices"] do
        kind = if choice in @rejections, do: "reject_once", else: "allow_once"
        %{"optionId" => choice, "name" => String.capitalize(choice), "kind" => kind}
      end

    case Agent.request_permission(agent, session, tool_call(decision, proposal), options,
           timeout: @permission_ms
         ) do
      {:ok, %{"outcome" => %{"outcome" => "selected", "optionId" => choice}}} -> {:ok, choice}
      _cancelled -> :cancelled
    end
  end

  defp tool_call(decision, proposal) do
    call = %{"toolCallId" => decision["wait_id"], "title" => decision["prompt"]}

    case proposal do
      %{"tool" => tool, "arguments" => arguments} ->
        call
        |> Map.merge(%{"kind" => kind(tool), "rawInput" => arguments})
        |> locations(arguments)

      _none ->
        Map.put(call, "kind", "other")
    end
  end

  defp kind(tool) when tool in ["edit", "write"], do: "edit"
  defp kind(tool) when tool in ["bash", "run_check"], do: "execute"
  defp kind(_tool), do: "other"

  defp locations(call, %{"path" => path}) when is_binary(path),
    do: Map.put(call, "locations", [%{"path" => path}])

  defp locations(call, _arguments), do: call

  defp fail(session, context) do
    Agent.agent_message(context.agent, session, "Jidoka could not complete this work.")
    Agent.finish_prompt(context.agent, context.prompt_id, "end_turn")
  end

  defp work(state, id), do: %{"agent_id" => state.agent_id, "id" => id}

  defp call(state, operation, data) do
    with {:ok, signal} <- Catalog.request_signal(operation, data, "/jidoka/link/adapter"),
         {:ok, %Signal{data: %{"status" => "ok", "result" => result}}} <- state.request.(signal) do
      {:ok, result}
    else
      {:ok, %Signal{data: %{"status" => "error", "error" => %{"code" => code}}}} -> {:error, code}
      _other -> {:error, "link_unavailable"}
    end
  end

  defp prompt_text([_first | _] = blocks) do
    if Enum.all?(blocks, &match?(%{"type" => "text", "text" => text} when is_binary(text), &1)) do
      {:ok, Enum.map_join(blocks, "\n", & &1["text"])}
    else
      {:error, :unsupported_content}
    end
  end

  defp prompt_text(_blocks), do: {:error, :unsupported_content}

  defp invalid_params(message), do: %{"code" => -32_602, "message" => message}
  defp failure(code), do: %{"code" => -32_603, "message" => "Link request failed (#{code})"}
end
