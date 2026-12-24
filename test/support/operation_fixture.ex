defmodule JidokaTest.OperationFixture do
  @moduledoc false

  import ExUnit.Callbacks
  import Mimic

  alias Jido.{Agent, AgentServer, Persistence, Signal}
  alias Jido.Agent.Address
  alias Jido.AgentServer.{Pending, Status, TurnResult}
  alias Jido.Exec.Wait
  alias Jido.Persistence.Store
  alias Jidoka.{Agents, Inference, Storage}
  alias Jidoka.Runtime.Work
  alias JidokaTest.Agents.ReviewAgent
  alias JidokaTest.ReviewHost

  @adapter {Jido.Persistence.ETS, [table: :operation_fixture]}
  @instance Jidoka.Jido

  # The unit suite runs without the application. Keep the real Session codec
  # and revision checks. Stub only the SQL boundary for one indexed Address.
  def setup(_context) do
    start_supervised!(Jido.Persistence.ETS)
    previous = Application.get_env(:jidoka, :decision_policy)
    Application.put_env(:jidoka, :decision_policy, ReviewHost)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:jidoka, :decision_policy, previous),
        else: Application.delete_env(:jidoka, :decision_policy)
    end)

    stub(Storage, :checkpoint_adapter, fn -> @adapter end)

    stub(Storage, :compare_and_swap_checkpoints, &write_checkpoints/2)

    repo = Storage.repo()
    stub(repo, :transact, fn fun -> fun.() end)
    stub(repo, :one, fn %Ecto.Query{} -> row() end)
    stub(repo, :all, fn %Ecto.Query{} -> List.wrap(row()) end)

    stub(repo, :insert_all, fn Work, [fields], _options ->
      put_row(fields)
      {1, nil}
    end)

    stub(repo, :update_all, fn %Ecto.Query{}, [set: fields] ->
      put_row(Map.merge(row(), Map.new(fields)))
      {1, nil}
    end)

    stub(Phoenix.PubSub, :local_broadcast, fn Jidoka.PubSub, _, _ -> :ok end)
    stub(Jido, :agent_address, fn @instance, id -> {:ok, address(id)} end)
    stub(Jido, :resolve_agent, fn @instance, _ -> {:error, :not_found} end)
    stub(Jido, :activate_agent, fn @instance, _ -> {:ok, self()} end)
    stub(Jido, :turn_result, fn @instance, _, {:chain, _} -> {:error, :not_found} end)
    stub(Jido, :status, fn @instance, _ -> status(:waiting, :passivated) end)
    stub(AgentServer, :status, fn _ -> status(:idle, :active) end)
    stub(AgentServer, :await_ready, fn _ -> :ok end)
    stub(Agents, :runtime_revision, fn "review" -> {:ok, revision()} end)
    stub(Agents, :load_definition, fn "review", 1 -> {:ok, definition()} end)
    stub(Agents, :instance_revision, fn "review", 1 -> {:ok, revision(), definition()} end)
    stub(Inference, :bind_context, fn "review", 1, context, nil -> {:ok, context} end)

    stub(Persistence, :load_agent_with_revision, fn @instance, ReviewAgent, _, _ ->
      case Process.get(:checkpoint) do
        nil -> {:error, :not_found}
        agent -> {:ok, agent, 1}
      end
    end)

    stub(Jido, :create_agent, fn @instance, address, _definition -> {:ok, address} end)

    stub(Jido, :create_agent, fn @instance, address, pinned, opts ->
      agent = Agent.instantiate!(pinned, id: address.id, state: opts[:state])
      Process.put(:checkpoint, agent)
      {:ok, address}
    end)

    :ok
  end

  defp write_checkpoints(store, entries) do
    Enum.reduce_while(entries, :ok, fn {key, previous, data}, _ ->
      case Store.compare_and_swap(store, key, previous, data) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp revision, do: %{id: "review", definition_version: 1}
  defp definition, do: Agent.definition(ReviewAgent)
  def address(id), do: Address.new!(namespace: "unit", id: id)

  def row, do: Process.get(:work_row)

  def put_row(fields) do
    defaults = %{
      turn_id: nil,
      session_id: nil,
      binding_digest: nil,
      last_outcome: nil,
      waiting: %{}
    }

    Process.put(:work_row, Map.merge(defaults, fields))
  end

  def status(state, residency, waits \\ []) do
    struct(Status,
      work_state: state,
      residency: residency,
      active_turn_id: "turn",
      queue_depth: 0,
      admission: :open,
      waits: waits
    )
  end

  def wait(id \\ "a") do
    %Wait{
      id: id,
      execution_id: "turn",
      path: ["draft"],
      opened_at: 1,
      options: [
        %{
          name: "review",
          event: "review.answer",
          match: %{ticket: "private-match"},
          deadline: nil
        }
      ]
    }
  end

  def turn(:waiting), do: struct(TurnResult, status: :waiting, waits: [wait()], turn_id: "turn")

  def turn(:committed) do
    reply = Signal.new!("review.finished", %{output: "private reply"}, source: "/fixture")
    struct(TurnResult, status: :committed, reply: reply, turn_id: "turn")
  end

  def turn(status), do: struct(TurnResult, status: status, turn_id: "turn")

  def submit(result) do
    pending = %Pending{turn_id: "turn", request_id: "req"}

    expect(Jido, :submit, fn @instance, _, %{id: "turn"}, opts ->
      true = opts[:result_handoff]
      pending
    end)

    expect(AgentServer, :await, fn ^pending, _ -> {:ok, turn(result)} end)
  end
end
