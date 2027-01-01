defmodule Jidoka.Runtime.OrchestrationTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.{Agent, AgentServer, Persistence, Session, Signal}
  alias Jido.Agent.Address
  alias Jido.AgentServer.{Pending, Status, TurnResult}
  alias Jido.Persistence.{Config, Store}
  alias Jidoka.{Agents, Chat, Runtime, Storage}

  @instance Jidoka.Jido
  @agent "reviewer"
  @version_key "jidoka_runtime_definition_version"
  @adapter {Jido.Persistence.ETS, [table: :runtime_unit_checkpoint]}
  @turn "reply_review"

  test "activates only the requested durable definition and waits for readiness" do
    address = address()
    worker = self()
    definition = definition()
    agent = %Agent{name: "Reviewer", metadata: %{@version_key => 3}}

    expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    expect(Agents, :load_definition, fn @agent, 3 -> {:ok, definition} end)

    expect(Persistence, :load_agent_with_revision, fn @instance, Agent, @agent, opts ->
      assert opts == [instance: @instance, partition: address.partition]
      {:ok, agent, 8}
    end)

    expect(Jido, :activate_agent, fn @instance, ^address -> {:ok, worker} end)
    expect(AgentServer, :await_ready, fn ^worker -> :ok end)

    assert {:ok, %{definition_version: 3, residency: :active}} =
             Runtime.activate_agent(@agent, definition_version: 3)
  end

  test "creates a checkpoint with the requested revision before first activation" do
    address = address()
    worker = self()

    expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    expect(Agents, :load_definition, fn @agent, 4 -> {:ok, definition()} end)

    expect(Persistence, :load_agent_with_revision, fn @instance, Agent, @agent, _opts ->
      {:error, :not_found}
    end)

    expect(Jido, :create_agent, fn @instance, ^address, definition ->
      assert definition.module == Agent
      assert definition.metadata == %{@version_key => 4, "custom" => "kept"}
      {:ok, address}
    end)

    expect(Jido, :activate_agent, fn @instance, ^address -> {:ok, worker} end)
    expect(AgentServer, :await_ready, fn ^worker -> {:error, :activation_failed} end)

    assert {:error, :activation_failed} = Runtime.activate_agent(@agent, definition_version: 4)
  end

  test "rejects an exact activation when the checkpoint belongs to a different revision" do
    address = address()

    expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    expect(Agents, :load_definition, fn @agent, 3 -> {:ok, definition()} end)

    expect(Persistence, :load_agent_with_revision, fn @instance, Agent, @agent, _opts ->
      {:ok, %Agent{name: "Reviewer", metadata: %{@version_key => 2}}, 5}
    end)

    reject(&Jido.activate_agent/2)

    assert {:error, :instance_revision_conflict} =
             Runtime.activate_agent(@agent, definition_version: 3)
  end

  test "updates an older Operator checkpoint only when its saved revision is still current" do
    address = address("operator")
    worker = self()
    definition = definition()
    saved = Agent.instantiate!(%{definition | metadata: %{@version_key => 2}}, id: "operator")
    snapshot = Agent.definition(saved)

    expect(Agents, :operator, fn -> {:ok, %{definition_version: 3}} end)
    expect(Jido, :agent_address, fn @instance, "operator" -> {:ok, address} end)
    assert {:error, {:agent_stream_conflict, 3}} = Runtime.activate_operator(2)

    expect(Agents, :operator, fn -> {:ok, %{definition_version: 3}} end)
    expect(Jido, :agent_address, fn @instance, "operator" -> {:ok, address} end)
    expect(Agents, :load_definition, fn "operator", 3 -> {:ok, definition} end)

    expect(Persistence, :load_agent_with_revision, fn @instance, Agent, "operator", _opts ->
      {:ok, saved, 8}
    end)

    expect(Jido, :resolve_agent, fn @instance, ^address -> {:ok, worker} end)
    expect(AgentServer, :status, fn ^worker -> worker_status(address) end)
    expect(Jido, :stop_agent, fn @instance, ^worker -> :ok end)

    expect(Jido, :replace_agent, fn @instance, ^address, next, [expected: ^snapshot] ->
      assert next.metadata[@version_key] == 3
      assert next.module == Agent
      {:ok, address}
    end)

    expect(Jido, :activate_agent, fn @instance, ^address -> {:ok, worker} end)
    expect(AgentServer, :await_ready, fn ^worker -> :ok end)

    assert {:ok, %{definition_version: 3, residency: :active}} = Runtime.activate_operator(3)
  end

  test "upgrades only a changed checkpoint reference and tries the same revision again" do
    address = address()
    worker = self()
    saved = %Agent{name: "Reviewer", metadata: %{@version_key => 3}}

    expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    expect(Agents, :load_definition, 2, fn @agent, 3 -> {:ok, definition()} end)

    expect(Persistence, :load_agent_with_revision, fn @instance, Agent, @agent, _opts ->
      {:error, %{code: :changed_reference}}
    end)

    expect(Persistence, :upgrade_agent, fn @instance, Agent, @agent, action, opts ->
      assert action == Runtime.CheckpointUpgrade
      assert opts[:partition] == address.partition
      {:ok, saved, 9}
    end)

    expect(Persistence, :load_agent_with_revision, fn @instance, Agent, @agent, _opts ->
      {:ok, saved, 9}
    end)

    expect(Jido, :activate_agent, fn @instance, ^address -> {:ok, worker} end)
    expect(AgentServer, :await_ready, fn ^worker -> :ok end)

    assert {:ok, %{definition_version: 3}} = Runtime.activate_agent(@agent, definition_version: 3)
  end

  test "saves submitted Action input and output before passivating a closed Session" do
    session = Session.new(id: "review")
    {address, worker, request, pending} = start_action_turn(session, :full)
    result = turn(address, :committed)
    expect(AgentServer, :await, fn ^pending, 30_000 -> {:ok, result} end)

    expect(Storage, :compare_and_swap_checkpoints, fn _store, [block, head] ->
      assert {"jidoka:runtime:session:v1:review", :not_found, header} = head
      assert {key, :not_found, document} = block
      assert String.ends_with?(key, ":turn:#{Base.url_encode64(@turn, padding: false)}")
      assert {:ok, config} = Config.open(@adapter)

      assert {:ok, %{agent_id: @agent, session: %{"status" => "closed"}, last: @turn}} =
               Config.decode(config, header)

      assert {:ok,
              %{
                previous: nil,
                entries: [
                  %{"payload" => %{"role" => "user", "text" => "Review this."}},
                  %{"payload" => %{"role" => "assistant", "text" => "Reviewed."}}
                ]
              }} = Config.decode(config, document)

      send(self(), :session_saved)
      :ok
    end)

    expect(Jido, :stop_agent, fn @instance, ^worker ->
      assert_received :session_saved
      {:error, :passivation_busy}
    end)

    assert {:error, {:agent_stop_failed, "review", :passivation_busy}} =
             Runtime.run_session(@agent, session, request)
  end

  test "returns a stable unknown outcome if the result wait expires" do
    session = Session.new(id: "review")
    {_address, _worker, request, pending} = start_action_turn(session, :none)
    expect(AgentServer, :await, fn ^pending, 30_000 -> {:error, :timeout} end)
    expect(AgentServer, :abandon, fn ^pending -> :ok end)
    reject(&Storage.compare_and_swap_checkpoints/2)

    assert {:error, {:turn_outcome_unknown, @turn}} =
             Runtime.run_turn(@agent, session, request, action_history: :none)
  end

  test "preserves an uncommitted Turn and does not save it in the Session" do
    session = Session.new(id: "review")
    {address, _worker, request, pending} = start_action_turn(session, :full)
    result = turn(address, :failed)
    expect(AgentServer, :await, fn ^pending, 30_000 -> {:ok, result} end)
    reject(&Storage.compare_and_swap_checkpoints/2)

    assert {:error, {:turn_not_committed, ^result}} =
             Runtime.run_turn(@agent, session, request)
  end

  test "a prepared Chat Turn can be cancelled only if the Runtime has not committed it" do
    address = address()
    work = %{id: @turn, status: :prepared, agent_id: @agent}

    for {result, expected} <- [
          {{:ok, turn(address, :committed)}, {:error, :turn_not_cancelable}},
          {{:ok, turn(address, :cancelled)}, {:ok, %{id: @turn}}},
          {{:error, :not_found}, {:ok, %{id: @turn}}}
        ] do
      expect(Chat, :authorized_turn, fn "owner", "room_review", @agent, @turn -> {:ok, work} end)
      expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
      expect(Jido, :cancel_turn, fn @instance, ^address, @turn -> {:error, :stale_turn} end)
      expect(Jido, :turn_result, fn @instance, ^address, @turn -> result end)

      if match?({:ok, _}, expected) do
        expect(Chat, :reply_work, fn {:cancel, ^work} -> expected end)
      end

      assert Runtime.cancel_chat_turn("owner", "room_review", @agent, @turn) == expected
    end
  end

  test "leaves timed-out cancellation pending and cancels unsubmitted work in Chat" do
    address = address()
    work = %{id: @turn, status: :prepared, agent_id: @agent}

    expect(Chat, :authorized_turn, fn "owner", "room_review", @agent, @turn -> {:ok, work} end)
    expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    expect(Jido, :cancel_turn, fn @instance, ^address, @turn -> exit({:timeout, :cancel}) end)

    assert {:error, :cancellation_pending} =
             Runtime.cancel_chat_turn("owner", "room_review", @agent, @turn)

    pending = %{work | status: :pending}
    expect(Chat, :authorized_turn, fn "owner", "room_review", @agent, @turn -> {:ok, pending} end)
    expect(Chat, :reply_work, fn {:cancel, ^pending} -> {:ok, %{pending | status: :done}} end)

    assert {:ok, %{status: :done}} =
             Runtime.cancel_chat_turn("owner", "room_review", @agent, @turn)
  end

  test "acknowledges retained results and does not acknowledge a still-running Turn" do
    address = address()
    worker = self()
    result = turn(address, :committed)

    expect(Jido, :agent_address, 3, fn @instance, @agent -> {:ok, address} end)
    expect(Jido, :turn_result, fn @instance, ^address, @turn -> {:ok, result} end)
    expect(Jido, :acknowledge_turn_result, fn @instance, ^address, @turn -> :ok end)
    assert :ok = Runtime.acknowledge_chat_turn(@agent, @turn)

    expect(Jido, :turn_result, 2, fn @instance, ^address, @turn -> {:error, :not_found} end)
    expect(Jido, :resolve_agent, fn @instance, ^address -> {:ok, worker} end)

    expect(AgentServer, :status, fn ^worker ->
      %{worker_status(address) | active_turn_id: @turn}
    end)

    assert {:error, :chat_turn_in_progress} = Runtime.acknowledge_chat_turn(@agent, @turn)

    expect(Jido, :resolve_agent, fn @instance, ^address -> {:error, :not_found} end)
    assert :ok = Runtime.acknowledge_chat_turn(@agent, @turn)
  end

  test "reuses a committed Chat Turn without submitting or saving it twice" do
    address = address()
    room = %{id: "room_review"}
    session = Session.new(metadata: %{"chat_turn_id" => @turn})
    result = turn(address, :committed)

    expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)

    expect(Chat, :reply_work, fn {:get, @turn} ->
      {:ok, %{status: :prepared, room_id: room.id}}
    end)

    expect(Jido, :turn_result, fn @instance, ^address, @turn -> {:ok, result} end)

    expect(Chat, :record_turn_event, fn @turn, :runtime_result, details, nil, nil ->
      assert details == %{status: :committed, activation_id: "activation", durability: :durable}
      :ok
    end)

    expect(Chat, :record_turn_event, fn @turn, :session_saved, %{status: :ok}, nil, nil -> :ok end)

    reject(&Jido.submit/4)
    reject(&Storage.compare_and_swap_checkpoints/2)
    assert {:ok, ^result} = Runtime.run_chat_turn(@agent, room, session, request())
  end

  test "rejects Chat work for another room and recognizes work that was cancelled" do
    address = address()
    room = %{id: "room_review"}
    session = Session.new()

    expect(Jido, :agent_address, 2, fn @instance, @agent -> {:ok, address} end)

    expect(Chat, :reply_work, fn {:get, @turn} ->
      {:ok, %{status: :prepared, room_id: "other"}}
    end)

    assert {:error, :reply_conflict} = Runtime.run_chat_turn(@agent, room, session, request())

    expect(Chat, :reply_work, fn {:get, @turn} ->
      {:ok, %{status: :done, failure: "cancelled"}}
    end)

    assert {:error, :turn_cancelled} = Runtime.run_chat_turn(@agent, room, session, request())
  end

  test "admits one prepared Operator Turn with stream routing and saves its activation result" do
    address = address("operator")
    worker = self()

    room = %{
      id: "room_review",
      kind: :dm,
      owner: {:human, "owner"},
      direct_agent_id: "operator",
      agents: [%{agent_id: "operator"}]
    }

    work = %{status: :prepared, room_id: room.id, id: @turn, trigger_id: "post-1"}
    session = Session.new(id: "review")
    request = %{request() | data: %{"input" => "Review this.", stream: false}}
    pending = %Pending{turn_id: @turn, request_id: "request"}
    result = turn(address, :committed)

    expect(Jido, :agent_address, fn @instance, "operator" -> {:ok, address} end)
    expect(Chat, :reply_work, fn {:get, @turn} -> {:ok, work} end)
    expect(Jido, :turn_result, 2, fn @instance, ^address, @turn -> {:error, :not_found} end)
    expect(Agents, :runtime_revision, fn "operator" -> {:ok, %{definition_version: 1}} end)
    expect(Jido, :activate_agent, fn @instance, ^address -> {:ok, worker} end)
    expect(AgentServer, :status, 2, fn ^worker -> worker_status(address) end)

    for stage <- [:agent_ready, :submitted, :runtime_result, :session_saved] do
      expect(Chat, :record_turn_event, fn @turn, ^stage, details, nil, nil ->
        send(self(), {:stage, stage, details})
        :ok
      end)
    end

    expect(Jido, :submit, fn @instance, ^address, signal, opts ->
      assert signal.data.stream
      assert opts[:result_handoff] == true
      context = opts[:context]
      assert context.jidoka_chat_automatic_reply
      assert context.jidoka_chat_room_id == room.id
      assert context.jidoka_operator_dm_id == room.id

      assert {Runtime.ChatReplyStream,
              [owner: "owner", room: "room_review", turn: @turn, trigger: "post-1"]} =
               context.jido_ai_dispatch

      assert [
               Runtime.OperatorSkills,
               {Runtime.RepairHandoff,
                %{owner_id: "owner", room_id: "room_review", parent_turn: @turn}}
             ] == context.jido_ai_tool_sources

      pending
    end)

    expect(AgentServer, :await, fn ^pending, 30_000 -> {:ok, result} end)
    expect(Storage, :checkpoint_adapter, fn -> @adapter end)

    expect(Store, :read, fn @adapter, "jidoka:runtime:session:v1:review" ->
      {:error, :not_found}
    end)

    expect(Storage, :compare_and_swap_checkpoints, fn @adapter,
                                                      [_block, {_key, :not_found, data}] ->
      assert {:ok, config} = Config.open(@adapter)

      assert {:ok, %{agent_id: "operator", session: %{"metadata" => %{"chat_turn_id" => @turn}}}} =
               Config.decode(config, data)

      :ok
    end)

    assert {:ok, ^result} = Runtime.run_chat_turn("operator", room, session, request)
    assert_received {:stage, :agent_ready, %{activation_id: "activation"}}
    assert_received {:stage, :submitted, %{activation_id: "activation"}}
    assert_received {:stage, :runtime_result, %{status: :committed}}
    assert_received {:stage, :session_saved, %{status: :ok}}
  end

  test "does not submit a second Chat Turn when the resident worker is busy" do
    address = address()
    worker = self()
    room = %{id: "room_review"}
    work = %{status: :prepared, room_id: room.id, id: @turn}
    expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    expect(Chat, :reply_work, fn {:get, @turn} -> {:ok, work} end)
    expect(Jido, :turn_result, fn @instance, ^address, @turn -> {:error, :not_found} end)
    expect(Agents, :runtime_revision, fn @agent -> {:ok, %{definition_version: 2}} end)
    expect(Jido, :activate_agent, fn @instance, ^address -> {:ok, worker} end)

    expect(AgentServer, :status, fn ^worker ->
      %{worker_status(address) | work_state: :running}
    end)

    reject(&Jido.submit/4)

    assert {:error, :chat_turn_in_progress} =
             Runtime.run_chat_turn(@agent, room, Session.new(), request())
  end

  test "reports terminal cancelled and failed Chat outcomes without saving their Session" do
    address = address()
    room = %{id: "room_review"}
    work = %{status: :prepared, room_id: room.id, id: @turn}

    for {status, error} <- [cancelled: :turn_cancelled, failed: :chat_turn_failed] do
      result = turn(address, status)
      expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
      expect(Chat, :reply_work, fn {:get, @turn} -> {:ok, work} end)
      expect(Jido, :turn_result, fn @instance, ^address, @turn -> {:ok, result} end)

      expect(Chat, :record_turn_event, fn @turn, :runtime_result, %{status: ^status}, nil, nil ->
        :ok
      end)

      assert {:error, ^error} = Runtime.run_chat_turn(@agent, room, Session.new(), request())
    end
  end

  test "returns the durable open Session for a normal Action Turn" do
    session = Session.new(id: "review")
    {address, _worker, request, pending} = start_action_turn(session, :full)
    result = turn(address, :committed)
    expect(AgentServer, :await, fn ^pending, 30_000 -> {:ok, result} end)

    expect(Storage, :compare_and_swap_checkpoints, fn @adapter,
                                                      [_block, {_key, :not_found, data}] ->
      assert {:ok, config} = Config.open(@adapter)

      assert {:ok, %{session: %{"id" => "review", "status" => "open"}}} =
               Config.decode(config, data)

      :ok
    end)

    assert {:ok,
            %{turn: ^result, session: %Session{id: "review", status: :open, thread: %{rev: 2}}}} =
             Runtime.run_turn(@agent, session, request)

    assert {:error, :session_closed} = Runtime.run_turn(@agent, Session.close(session), request)
  end

  test "a saved headless result retries delivery without submitting another turn" do
    address = address()
    signal = request()
    pending = %Pending{turn_id: @turn, request_id: "headless"}
    result = turn(address, :committed)
    table = :ets.new(:saved, [:set])
    stub(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    stub(Storage, :checkpoint_adapter, fn -> @adapter end)

    stub(Store, :read, fn _, key ->
      case :ets.lookup(table, key) do
        [] -> {:error, :not_found}
        [{^key, bytes}] -> {:ok, bytes, {:token, "head"}}
      end
    end)

    expect(Storage, :compare_and_swap_checkpoints, fn _,
                                                      [_, {key, :not_found, index}, _] = writes ->
      assert String.starts_with?(key, "jidoka:runtime:headless:")
      for {k, :not_found, bytes} <- writes, do: assert(:ets.insert_new(table, {k, bytes}))
      send(self(), {:index, key, index})
      :ok
    end)

    # Subscribers to the Agent's runs and to its tracked work hear of the save.
    expect(Phoenix.PubSub, :local_broadcast, 2, fn
      Jidoka.PubSub, "agent_runs:reviewer", {:jidoka, :agent_run_saved, @agent, @turn} ->
        assert :ets.info(table, :size) == 3
        :ok

      Jidoka.PubSub, "agent_work:reviewer", {:jidoka, :agent_work_changed, @agent, _id} ->
        assert :ets.info(table, :size) == 3
        :ok
    end)

    expect(Jido, :turn_result, 2, fn @instance, ^address, @turn -> {:error, :not_found} end)
    expect(Agents, :runtime_revision, fn @agent -> {:ok, %{definition_version: 3}} end)
    expect(Agents, :load_definition, fn @agent, 3 -> {:ok, definition()} end)

    expect(Persistence, :load_agent_with_revision, fn @instance, Agent, @agent, _ ->
      {:ok, %Agent{name: "Reviewer", metadata: %{@version_key => 3}}, 8}
    end)

    expect(Jido, :activate_agent, fn @instance, ^address -> {:ok, self()} end)
    expect(AgentServer, :status, fn _ -> worker_status(address) end)

    expect(Jido, :submit, fn @instance, ^address, ^signal, opts ->
      assert opts[:result_handoff]
      assert opts[:context].host == @agent
      pending
    end)

    expect(AgentServer, :await, fn ^pending, 300_000 -> {:ok, result} end)
    expect(Jido, :turn_result, fn @instance, ^address, @turn -> {:ok, result} end)
    expect(Jido, :acknowledge_turn_result, fn @instance, ^address, @turn -> :ok end)
    opts = [context: {__MODULE__, :host_context}, result: {__MODULE__, :deliver}]
    assert {:error, :retry} = Runtime.run_headless(@agent, signal, opts)
    assert_received {:index, key, bytes}
    assert_received {:delivery, %{"output" => "Reviewed."} = saved}
    expect(Jido, :turn_result, fn @instance, ^address, @turn -> {:error, :not_found} end)
    assert {:ok, ^saved} = Runtime.run_headless(@agent, signal, opts)
    assert_received {:delivery, ^saved}
    refute_received :repeated_context

    expect(Storage, :checkpoint_page, fn prefix, nil, 20 ->
      assert String.starts_with?(key, prefix)
      {:ok, [{key, bytes}], key}
    end)

    assert {:ok, %{sessions: [%{turn_id: @turn}], next: ^key}} = Runtime.headless_sessions(@agent)
    assert {:error, :invalid_session_page} = Runtime.headless_sessions("other", after: key)
    assert {:error, :invalid_headless_signal} = Runtime.start_headless(@agent, %{})
    assert {:error, :session_not_found} = Runtime.headless_trace(@agent, "chat")
  end

  def host_context(agent) do
    if Process.put(:context_requested, true), do: send(self(), :repeated_context)
    %{host: agent}
  end

  def deliver(result) do
    send(self(), {:delivery, result})
    if Process.put(:delivery_attempted, true), do: :ok, else: {:error, :retry}
  end

  defp start_action_turn(session, history) do
    address = address()
    worker = self()
    request = request()
    pending = %Pending{turn_id: @turn, request_id: "request"}

    expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    expect(Storage, :checkpoint_adapter, fn -> @adapter end)

    expect(Store, :read, 2, fn _store, key ->
      assert String.starts_with?(key, "jidoka:runtime:session:")
      {:error, :not_found}
    end)

    expect(Agents, :runtime_revision, fn @agent -> {:ok, %{definition_version: 3}} end)
    expect(Agents, :load_definition, fn @agent, 3 -> {:ok, definition()} end)

    expect(Persistence, :load_agent_with_revision, fn @instance, Agent, @agent, _ ->
      {:ok, %Agent{name: "Reviewer", metadata: %{@version_key => 3}}, 8}
    end)

    expect(Jido, :activate_agent, fn @instance, ^address -> {:ok, worker} end)

    expect(Jido, :submit, fn @instance, ^address, ^request, opts ->
      assert opts[:turn_id] == @turn
      assert opts[:result_handoff] == false
      assert Map.has_key?(opts[:context], :jido_ai_inference_client)

      case history do
        :full -> assert opts[:context].jidoka_session == Session.encode(session)
        :none -> refute Map.has_key?(opts[:context], :jidoka_session)
      end

      pending
    end)

    {address, worker, request, pending}
  end

  defp address(id \\ @agent), do: Address.new!(namespace: "jidoka", id: id)

  defp definition, do: Agent.define!(%{name: "Reviewer", metadata: %{"custom" => "kept"}})

  defp request,
    do: Signal.new!("review.request", %{"input" => "Review this."}, id: @turn, source: "/test")

  defp turn(address, status) do
    %TurnResult{
      turn_id: @turn,
      agent_address: address,
      agent_activation_id: "activation",
      status: status,
      durability: :durable,
      agent_revision: 4,
      persistence_revision: 8,
      reply: Signal.new!("review.response", %{output: "Reviewed."}, source: "/test")
    }
  end

  defp worker_status(address) do
    %Status{
      agent_address: address,
      agent_activation_id: "activation",
      lifecycle: :alive,
      work_state: :idle,
      residency: :active,
      ready?: true,
      durability: :durable,
      agent_revision: 4,
      persistence_revision: 8,
      admission: :open,
      queue_depth: 0
    }
  end

  test "activation refuses stale revisions and unrelated code checkpoints" do
    address = address()
    stub(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)

    stub(Agents, :runtime_revision, fn @agent ->
      {:ok, %{code_owner: "host", definition_version: 3}}
    end)

    assert {:error, :code_agent_revision_not_current} =
             Runtime.activate_agent(@agent, definition_version: 2)

    expect(Agents, :load_definition, fn @agent, 3 -> {:ok, definition()} end)
    expect(Agents, :code_agent_declared?, fn @agent -> true end)

    expect(Persistence, :load_agent_with_revision, fn @instance, Agent, @agent, _ ->
      {:ok, %Agent{name: "Unrelated", metadata: %{@version_key => 3}}, 8}
    end)

    assert {:error, {:code_agent_checkpoint_conflict, @agent, 3}} =
             Runtime.activate_agent(@agent, definition_version: 3)

    stub(Agents, :runtime_revision, fn @agent -> {:error, :code_agent_not_declared} end)

    assert {:error, :code_agent_not_declared} =
             Runtime.activate_agent(@agent, definition_version: 3)
  end

  test "a review wait stays pending and only its saved terminal successor is acknowledged" do
    address = address()
    session = Session.new(id: Runtime.SessionStore.headless_id(@agent, @turn))
    stub(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)

    stub(Runtime.SessionStore, :headless_request, fn @agent, @turn, digest ->
      {:pending, %{base: session, request: %{"digest" => digest}}}
    end)

    reject(&Jido.submit/4)
    terminal = %{turn(address, :committed) | turn_id: "review-successor"}

    expect(Jido, :turn_result, fn @instance, ^address, {:chain, @turn} ->
      {:ok, turn(address, :waiting)}
    end)

    expect(Jido, :turn_result, 2, fn @instance, ^address, {:chain, @turn} -> {:ok, terminal} end)

    expect(Runtime.SessionStore, :append, fn _, @turn, saved ->
      assert saved.metadata["jidoka_headless"]["output"] == "Reviewed."
      send(self(), :saved)
      :ok
    end)

    expect(Jido, :acknowledge_turn_result, fn @instance, ^address, "review-successor" ->
      assert_received :saved
      :ok
    end)

    assert {:error, {:turn_outcome_unknown, @turn}} = Jidoka.run(@agent, request())
    assert {:ok, %{"turn_id" => @turn, "output" => "Reviewed."}} = Jidoka.run(@agent, request())
  end

  test "failed delivery retries the saved slot without a new submission" do
    signal = request()
    stub(Jido, :agent_address, fn @instance, @agent -> {:ok, address()} end)
    saved = %{"turn_id" => @turn, "status" => "completed"}
    expect(Runtime.SessionStore, :headless_request, 2, fn @agent, @turn, _ -> {:ok, saved} end)
    expect(Jido, :turn_result, 2, fn _, _, {:chain, @turn} -> {:error, :not_found} end)
    reject(&Jido.submit/4)
    opts = [host_run: :signal, result: {__MODULE__, :deliver}]
    assert {:error, :retry} = Runtime.run_headless(@agent, signal, opts)
    assert {:ok, ^saved} = Runtime.run_headless(@agent, signal, opts)
    assert_received {:delivery, ^saved}
    assert_received {:delivery, ^saved}
  end

  test "a terminal failure stays readable and is never returned as a success" do
    stub(Jido, :agent_address, fn @instance, @agent -> {:ok, address()} end)
    failure = %{"turn_id" => @turn, "status" => "failed", "output" => nil}
    expect(Runtime.SessionStore, :headless_request, fn @agent, @turn, _ -> {:ok, failure} end)
    expect(Jido, :turn_result, fn _, _, {:chain, @turn} -> {:error, :not_found} end)
    assert {:error, {:run_failed, ^failure}} = Jidoka.run(@agent, request())
  end

  test "persists a failed retained result and reports an acknowledgement failure" do
    address = address()
    stub(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    stub(Jido, :turn_result, fn @instance, ^address, @turn -> {:ok, turn(address, :failed)} end)

    stub(Runtime.SessionStore, :headless_request, fn @agent, @turn, {:legacy, _} ->
      {:error, :session_not_found}
    end)

    expect(Runtime.SessionStore, :prepare, fn @agent, base, @turn -> {:ok, %{base: base}} end)

    expect(Runtime.SessionStore, :append, fn %{base: %Session{}}, @turn, session ->
      assert session.status == :closed
      assert %{"status" => "failed", "output" => nil} = session.metadata["jidoka_headless"]
      :ok
    end)

    expect(Jido, :acknowledge_turn_result, fn @instance, ^address, @turn ->
      {:error, :unavailable}
    end)

    assert {:error, :unavailable} = Runtime.run_headless(@agent, request())
  end
end
