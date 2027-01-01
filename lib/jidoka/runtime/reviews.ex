defmodule Jidoka.Runtime.Reviews do
  @moduledoc false
  # Keeps the open tool review of each Agent so that the default decision
  # policy can describe it. Jido sends the request once, before the wait
  # opens. The table is in memory: a review that is open when Jidoka stops
  # cannot be described after the restart, and it expires unanswered.

  use GenServer

  @behaviour Jido.Signal.Dispatch.Adapter

  alias Jido.{Joi, Signal}

  @table __MODULE__
  @match [:review_id, :request_id, :run_id, :tool_round, :position, :tool_call_id]

  def start_link(_opts), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @impl GenServer
  def init(_opts) do
    {:ok, :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])}
  end

  @doc "Returns the destination for an Agent's review requests."
  def dispatch(agent_id), do: {__MODULE__, [agent: agent_id]}

  @impl Jido.Signal.Dispatch.Adapter
  def options_schema do
    Joi.keyword([agent: Joi.string() |> Joi.required()], unrecognized_keys: :error)
  end

  @impl Jido.Signal.Dispatch.Adapter
  def deliver(
        %Signal{type: "jido.ai.review.requested", data: %{tool_calls: [_call]} = data},
        opts
      ) do
    if :ets.whereis(@table) != :undefined, do: :ets.insert(@table, {opts[:agent], data})
    :ok
  end

  def deliver(_signal, _opts), do: :ok

  @doc "Reads the open review of one tool call in this Agent's operation."
  def fetch(agent_id, operation_id) do
    with true <- :ets.whereis(@table) != :undefined,
         [{^agent_id, %{session_id: ^operation_id, tool_calls: [call]} = review}] <-
           :ets.lookup(@table, agent_id),
         true <- review.expires_at_ms > System.system_time(:millisecond) do
      {:ok,
       %{
         id: review.review_id,
         match: Map.take(review, @match),
         tool: call.name,
         arguments: call.arguments,
         expires_at_ms: review.expires_at_ms
       }}
    else
      _unavailable -> {:error, :review_unavailable}
    end
  end
end
