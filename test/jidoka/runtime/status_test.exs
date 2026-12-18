defmodule Jidoka.Runtime.StatusTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Agent.Address
  alias Jido.AgentServer
  alias Jido.AgentServer.{Snapshot, Status}
  alias Jidoka.Agents.Revision
  alias Jidoka.Runtime

  @agent "reviewer"
  @instance Jidoka.Jido

  test "reports the running definition separately from the saved definition" do
    {address, worker} = resident_agent()

    expect(AgentServer, :status, fn ^worker -> active_status(address) end)
    expect(AgentServer, :snapshot, fn ^worker -> snapshot(address, "activation-1") end)

    assert {:ok, %{residency: :active, definition_version: 2, saved_definition_version: 3}} =
             Runtime.agent_status(@agent)
  end

  test "rejects a snapshot from a replacement activation" do
    {address, worker} = resident_agent()

    expect(AgentServer, :status, fn ^worker -> active_status(address) end)
    expect(AgentServer, :snapshot, fn ^worker -> snapshot(address, "activation-2") end)

    assert {:error, :runtime_status_unavailable} = Runtime.agent_status(@agent)
  end

  test "reports unavailable status when the worker stops after reporting active" do
    {address, worker} = resident_agent()

    expect(AgentServer, :status, fn ^worker -> active_status(address) end)

    expect(AgentServer, :snapshot, fn ^worker ->
      exit({{:shutdown, :result_acknowledged}, {:gen_statem, :call, [worker, :snapshot, 5_000]}})
    end)

    assert {:error, :runtime_status_unavailable} = Runtime.agent_status(@agent)
  end

  test "distinguishes a known nonresident Agent from a missing definition" do
    address = agent_address()

    for {resolution, residency} <- [
          not_found: :inactive,
          recovering: :activating,
          passivating: :passivating
        ] do
      saved_definition()
      expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
      expect(Jido, :resolve_agent, fn @instance, ^address -> {:error, resolution} end)

      assert {:ok, %{residency: ^residency, saved_definition_version: 3}} =
               Runtime.agent_status(@agent)
    end

    expect(Ash, :read_one, fn %Ash.Query{resource: Revision}, _opts -> {:ok, nil} end)
    assert {:error, :agent_not_found} = Runtime.agent_status("unknown")
  end

  test "reports non-active and initializing workers without reading their snapshot" do
    reject(&AgentServer.snapshot/1)

    for {residency, ready?, expected} <- [
          {:passivating, false, :passivating},
          {:active, false, :activating}
        ] do
      {address, worker} = resident_agent()

      expect(AgentServer, :status, fn ^worker ->
        %{active_status(address) | residency: residency, ready?: ready?}
      end)

      assert {:ok, %{residency: ^expected, saved_definition_version: 3} = result} =
               Runtime.agent_status(@agent)

      refute Map.has_key?(result, :definition_version)
    end

    address = agent_address()
    saved_definition()
    expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    expect(Jido, :resolve_agent, fn @instance, ^address -> {:error, :registry_unavailable} end)
    assert {:error, :registry_unavailable} = Runtime.agent_status(@agent)
  end

  test "reports a resident worker as unavailable when it supplies no status" do
    worker = self()
    expect(Jido, :list_agents, fn @instance -> [{@agent, worker}] end)
    expect(Jido, :list_agents, fn @instance, [partition: "chat"] -> [] end)
    expect(AgentServer, :status, fn ^worker, 500 -> {:error, :not_ready} end)

    assert {:ok, [%{id: @agent, partition: "Agents", residency: :unavailable}]} =
             Runtime.resident_agents()
  end

  test "reports the configured persistence adapter and current services" do
    assert %{
             namespace: "jidoka/runtime/v1",
             persistence: AshJido.Persistence.Adapter,
             enabled?: enabled?,
             enabled_source: source,
             runtime_running?: running?,
             reply_worker_running?: reply_running?
           } = Runtime.configuration_status()

    assert enabled? == Application.get_env(:jidoka, :jido_enabled, true)
    assert source in [:default, :application, :environment]
    assert running? == is_pid(Process.whereis(@instance))
    assert reply_running? == is_pid(Process.whereis(Jidoka.Runtime.ChatReplies))
  end

  test "reports resident Agents and Chat rooms and marks a stopped worker unavailable" do
    agent = agent_address()
    worker = self()
    room_worker = start_supervised!({Agent, fn -> :room end})
    stop_supervised!(Agent)
    expect(Jido, :list_agents, fn @instance -> [{@agent, worker}] end)

    expect(Jido, :list_agents, fn @instance, [partition: "chat"] ->
      [{"review-room", room_worker}]
    end)

    expect(AgentServer, :status, 2, fn
      ^worker, 500 -> %{active_status(agent) | work_state: :running, active_turn_id: "turn-1"}
      ^room_worker, 500 -> exit(:noproc)
    end)

    assert {:ok,
            [
              %{
                id: @agent,
                partition: "Agents",
                namespace: agent.namespace,
                residency: :active,
                ready?: true,
                work_state: :running,
                queue_depth: 0,
                active_turn_id: "turn-1"
              },
              %{id: "review-room", partition: "Chat", residency: :unavailable}
            ]} == Runtime.resident_agents()
  end

  test "maps a Runtime inventory failure to a public error" do
    expect(Jido, :list_agents, fn @instance -> {:error, :registry_unavailable} end)
    assert {:error, :runtime_unavailable} = Runtime.resident_agents()
  end

  test "validates a definition version and action history before executing a Turn" do
    assert {:error, :invalid_activation_options} =
             Runtime.activate_agent(@agent, definition_version: 0)

    assert {:error, :invalid_action_history} =
             Runtime.run_turn(@agent, nil, nil, action_history: :partial)
  end

  defp saved_definition do
    expect(Ash, :read_one, fn %Ash.Query{resource: Revision}, _opts ->
      {:ok, %Revision{agent_id: @agent, version: 3, document: %{"id" => @agent}}}
    end)
  end

  defp resident_agent do
    worker = self()
    address = agent_address()
    saved_definition()
    expect(Jido, :agent_address, fn @instance, @agent -> {:ok, address} end)
    expect(Jido, :resolve_agent, fn @instance, ^address -> {:ok, worker} end)
    {address, worker}
  end

  defp agent_address, do: Address.new!(namespace: "jidoka", id: @agent)

  defp active_status(address) do
    %Status{
      agent_address: address,
      agent_activation_id: "activation-1",
      lifecycle: :alive,
      work_state: :idle,
      residency: :active,
      ready?: true,
      durability: :durable,
      agent_revision: 5,
      persistence_revision: 3,
      admission: :open,
      queue_depth: 0
    }
  end

  defp snapshot(address, activation) do
    %Snapshot{
      agent: %{metadata: %{"jidoka_runtime_definition_version" => 2}},
      agent_address: address,
      agent_activation_id: activation,
      agent_revision: 5,
      persistence_revision: 3,
      durability: :durable
    }
  end
end
