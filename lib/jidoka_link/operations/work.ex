defmodule JidokaLink.Operations.Work do
  @moduledoc false
  # Tracked work for any Agent or Agent instance, and the decisions it waits
  # for. Nothing here is specific to one Agent.

  alias Jido.Joi
  alias JidokaLink.Operation

  @page 50
  # A reply must arrive well inside the time a Link client waits for it.
  @wait 4_000
  @agent Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.required()
  @id Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.required()
  @work %{"agent_id" => @agent, "id" => @id}
  @decision %{"agent_id" => @agent, "wait_id" => @id, "revision" => @id}

  @published [
    Operation.published(__ENV__, :submit,
      id: "work.submit",
      kind: "command",
      version: 1,
      description:
        "Give an Agent or Agent instance a request to work on. Returns in a few seconds with the current state; the work continues. Follow it with work.get or the work.changed event. Repeat the same request_id to read the same work.",
      target: "agent_id",
      schema:
        Joi.object(
          %{
            "agent_id" => @agent,
            "input" => Joi.string() |> Joi.min(1) |> Joi.max(32_768) |> Joi.required(),
            "request_id" => Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.optional()
          },
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :get,
      id: "work.get",
      kind: "query",
      version: 1,
      description: "Read the state and the saved result of submitted work.",
      target: "agent_id",
      schema: Joi.object(@work, unrecognized_keys: :error)
    ),
    Operation.published(__ENV__, :cancel,
      id: "work.cancel",
      kind: "command",
      version: 1,
      description: "Stop submitted work that has not finished. Open decisions are withdrawn.",
      target: "agent_id",
      schema: Joi.object(@work, unrecognized_keys: :error)
    ),
    Operation.published(__ENV__, :events,
      id: "work.events",
      kind: "query",
      version: 1,
      description:
        "List what the work recorded, in order: model calls, tool calls, reviews and results.",
      target: "agent_id",
      schema:
        Joi.object(
          Map.put(@work, "offset", Joi.integer() |> Joi.min(0) |> Joi.optional()),
          unrecognized_keys: :error
        )
    ),
    Operation.published(__ENV__, :decisions,
      id: "decisions.list",
      kind: "query",
      version: 1,
      description: "List the decisions that work waits for and that you may answer.",
      target: :principal,
      schema: Joi.object(%{}, unrecognized_keys: :error)
    ),
    Operation.published(__ENV__, :decision,
      id: "decisions.get",
      kind: "query",
      version: 1,
      description:
        "Read one open decision. A review of a tool call includes the tool and its arguments.",
      target: :principal,
      schema: Joi.object(@decision, unrecognized_keys: :error)
    ),
    Operation.published(__ENV__, :answer,
      id: "decisions.answer",
      kind: "command",
      version: 1,
      description:
        "Answer one open decision with one of its choices. The revision must be the one you read. Returns the work's state a few seconds later; the work continues.",
      target: :principal,
      schema:
        Joi.object(
          Map.put(
            @decision,
            "choice",
            Joi.string() |> Joi.min(1) |> Joi.max(128) |> Joi.required()
          ),
          unrecognized_keys: :error
        )
    )
  ]

  @doc "Returns the published work and decision operations."
  def operations, do: [published: @published]

  @doc "Runs a work or decision operation for the current Link principal."
  def run(:submit, %{"agent_id" => agent, "input" => input} = request, _context) do
    id = request["request_id"] || Jido.Id.uuid7()
    work(Jidoka.start_operation(agent, input, turn_id: id, wait: @wait), agent)
  end

  def run(:get, %{"agent_id" => agent, "id" => id}, _context) do
    with :ok <- owned(agent, id), do: work(Jidoka.get_operation(id, wait: false), agent)
  end

  def run(:cancel, %{"agent_id" => agent, "id" => id}, _context) do
    with :ok <- owned(agent, id), do: work(Jidoka.cancel_operation(id), agent)
  end

  def run(:events, %{"agent_id" => agent, "id" => id} = request, _context) do
    offset = Map.get(request, "offset", 0)

    with :ok <- owned(agent, id),
         {:ok, %{entries: entries}} <- Jidoka.get_operation_trace(id) do
      {items, rest} = entries |> Enum.drop(offset) |> Enum.split(@page)
      next = if rest != [], do: offset + @page
      {:ok, %{"items" => Enum.map(items, &plain/1), "next_offset" => next}}
    else
      {:error, %{} = error} -> {:error, error}
      _error -> {:error, %{"code" => "work_not_found"}}
    end
  end

  def run(:decisions, _request, %{principal: caller}) do
    case Jidoka.list_decisions(caller) do
      {:ok, decisions} -> {:ok, %{"items" => Enum.map(decisions, &plain/1)}}
      {:error, :forbidden} -> {:error, :forbidden}
      {:error, _reason} -> {:error, %{"code" => "operation_failed"}}
    end
  end

  def run(:decision, request, %{principal: caller}) do
    with {:ok, decision} <- find(caller, request) do
      proposal =
        case Jidoka.get_decision_proposal(caller, decision) do
          {:ok, proposal} -> plain(proposal)
          {:error, _reason} -> nil
        end

      {:ok, %{"decision" => plain(decision), "proposal" => proposal}}
    end
  end

  def run(:answer, %{"choice" => choice} = request, %{principal: caller}) do
    with {:ok, decision} <- find(caller, request) do
      case Jidoka.answer_decision(caller, decision, choice, wait: @wait) do
        answered when answered in [:ok, {:ok, :pending}] ->
          work(Jidoka.get_operation(decision.operation_id, wait: false), decision.agent_id)

        {:error, :forbidden} ->
          {:error, :forbidden}

        {:error, :invalid_choice} ->
          {:error, %{"code" => "invalid_choice"}}

        {:error, :stale_decision} ->
          {:error, %{"code" => "stale_decision"}}

        {:error, _reason} ->
          {:error, %{"code" => "operation_failed"}}
      end
    end
  end

  # A reference names the wait and the wording that the caller read.
  defp find(caller, %{"agent_id" => agent, "wait_id" => wait, "revision" => revision}) do
    with {:ok, decisions} <- Jidoka.list_decisions(caller),
         %{} = decision <-
           Enum.find(
             decisions,
             &(&1.agent_id == agent and &1.wait_id == wait and &1.revision == revision)
           ) do
      {:ok, decision}
    else
      {:error, :forbidden} -> {:error, :forbidden}
      _other -> {:error, %{"code" => "stale_decision"}}
    end
  end

  # A grant names an Agent. Work of another Agent looks absent.
  defp owned(agent, id) do
    case Jidoka.get_operation(id, wait: false) do
      {:ok, %{agent_id: ^agent}} -> :ok
      _other -> {:error, %{"code" => "work_not_found"}}
    end
  end

  defp work({:ok, %{agent_id: agent} = operation}, agent) do
    {:ok,
     %{
       "id" => operation.id,
       "agent_id" => agent,
       "definition_id" => operation.definition_id,
       "definition_version" => operation.definition_version,
       "turn_id" => operation.turn_id,
       "status" => Atom.to_string(operation.status),
       "waiting" => operation.waits != [],
       "result" => operation.result
     }}
  end

  defp work({:error, code}, _agent)
       when code in [:operation_finished, :cancellation_pending, :turn_not_cancelable],
       do: {:error, %{"code" => Atom.to_string(code)}}

  defp work({:error, code}, _agent)
       when code in [:agent_not_found, :instance_not_found, :operation_not_found],
       do: {:error, %{"code" => "work_not_found"}}

  defp work({:error, :busy}, _agent), do: {:error, %{"code" => "agent_busy"}}
  defp work({:error, :invalid_run_request}, _agent), do: {:error, :invalid_input}
  defp work(_other, _agent), do: {:error, %{"code" => "operation_failed"}}

  defp plain(%DateTime{} = time), do: DateTime.to_iso8601(time)

  defp plain(%{} = map) when not is_struct(map),
    do: Map.new(map, &{key(elem(&1, 0)), plain(elem(&1, 1))})

  defp plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  defp plain(value) when is_boolean(value) or is_nil(value), do: value
  defp plain(value) when is_atom(value), do: Atom.to_string(value)
  defp plain(value) when is_binary(value) or is_number(value), do: value
  defp plain(value), do: inspect(value)

  defp key(key) when is_atom(key), do: Atom.to_string(key)
  defp key(key), do: key
end
