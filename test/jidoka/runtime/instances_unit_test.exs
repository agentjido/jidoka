defmodule Jidoka.Runtime.InstancesUnitTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jidoka.{Accounts, Runtime, Storage}
  alias Jidoka.Runtime.{Instances, Operations, WorkStore}
  alias JidokaTest.{OperationFixture, ReviewHost}
  import OperationFixture, except: [setup: 1]

  @moduletag :unit
  @id "instance:queue:12"
  @opts [definition_version: 1, state: %{count: 7}]

  setup {OperationFixture, :setup}

  setup do
    owner = %Accounts.User{node_owner: true, id: "owner"}
    stub(Accounts, :owner, fn -> {:ok, owner} end)
    %{owner: owner}
  end

  test "a stable key binds the initial state and exact saved revision", %{owner: owner} do
    assert {:ok, %{address: address, agent_id: @id} = instance} = create()
    assert address.id == @id
    refute Map.has_key?(instance, :binding_digest)
    assert {:ok, ^instance} = create()

    assert {:error, :instance_conflict} =
             Jidoka.create_agent_instance("review", "queue:12", definition_version: 1)

    assert {:ok, %{work_state: :idle, residency: :passivated} = idle} =
             Jidoka.get_agent_instance(owner, @id)

    assert {:ok, %{instances: [^idle], next: nil}} =
             Jidoka.list_agent_instances(owner, work_state: :idle, definition_id: nil)

    assert {:error, :instance_revision_conflict} =
             Jidoka.activate_agent(@id, definition_version: 2)

    assert {:ok, %{definition_version: 1}} = Jidoka.activate_agent(@id, definition_version: 1)

    submit(:waiting)
    assert {:ok, %{status: :waiting}} = Jidoka.start_operation(@id, ReviewHost.request("turn"))
    assert {:ok, [decision]} = Jidoka.list_decisions(:reviewer)
    assert decision.definition_id == "review"
    assert decision.agent_id == @id
    expect(Jido, :call, fn _, ^address, _, _ -> {:ok, turn(:committed)} end)
    assert :ok = Jidoka.answer_decision(:reviewer, decision, "approve")

    assert {:ok, %{work_state: :completed, last_outcome: "completed"} = done} =
             Jidoka.get_agent_instance(owner, @id)

    refute inspect(done) =~ "private"

    assert {:ok, %{instances: [^done]}} =
             Jidoka.list_agent_instances(owner, work_state: :completed)

    assert {:ok, ^instance} = create()
  end

  test "only an exact retry can adopt a checkpoint after an interrupted index write" do
    expect(Storage.repo(), :insert_all, fn _, _, _ -> {0, nil} end)
    assert {:error, :instance_conflict} = create()
    reject(&Jido.create_agent/4)

    assert {:error, :instance_conflict} =
             Jidoka.create_agent_instance("review", "queue:12",
               definition_version: 1,
               state: %{count: 8}
             )

    assert {:ok, %{agent_id: @id}} = create()
    assert :ok = Instances.verify(address(@id))
    assert :ok = Instances.verify(address("review"))
  end

  test "execution never replaces a missing, unreadable or different checkpoint" do
    assert {:ok, %{address: address}} = create()
    reject(&Jido.create_agent/4)
    reject(&Jido.activate_agent/2)
    different = Jido.Agent.instantiate!(Jido.Agent.define!(%{name: "Other"}), id: @id)

    for {stored, reason} <- [
          {{:ok, different, 4}, {:incompatible_definition, "review", 1}},
          {{:error, %{code: :changed_reference}}, {:incompatible_definition, "review", 1}},
          {{:error, :not_found}, :instance_checkpoint_missing},
          {{:error, :store_unavailable}, :store_unavailable}
        ] do
      expect(Jido.Persistence, :load_agent_with_revision, fn _, _, _, _ -> stored end)
      assert {:error, ^reason} = Instances.verify(address)
    end
  end

  test "private state stays out of status, even when a worker or the store is unavailable", %{
    owner: owner
  } do
    assert {:ok, _} = create()

    for {resolution, state} <- [
          {{:ok, self()}, :active},
          {{:error, :recovering}, :activating},
          {{:error, :passivating}, :passivating},
          {{:error, :stopped}, :unavailable}
        ] do
      expect(Jido, :resolve_agent, fn _, _ -> resolution end)

      assert {:ok, %{residency: ^state, work_state: :idle} = result} =
               Jidoka.get_agent_instance(owner, @id)

      refute Map.has_key?(result, :binding_digest)
    end

    expect(Jido, :agent_address, fn _, _ -> {:error, :offline} end)
    assert %{residency: :unavailable} = Operations.observe(row())
    expect(Jido, :resolve_agent, fn _, _ -> exit(:shutdown) end)
    assert %{residency: :unavailable} = Operations.observe(row())
    expect(Storage.repo(), :all, fn _ -> raise DBConnection.ConnectionError, "offline" end)
    assert {:error, :work_store_unavailable} = Runtime.list_agent_instances()
    expect(Storage.repo(), :one, fn _ -> raise DBConnection.ConnectionError, "offline" end)
    assert {:error, :work_store_unavailable} = create()
    expect(Storage.repo(), :update_all, fn _, _ -> {0, nil} end)
    assert {:error, :stale_operation} = WorkStore.waiting(@id, "old", %{})
  end

  test "the keyset cursor skips running work and retains the first matching row on the next page" do
    assert {:ok, _} = create()
    base = %{row() | work_state: "waiting", turn_id: "turn"}
    a = %{base | agent_id: "instance:a"}
    b = %{base | agent_id: "instance:b"}
    c = %{base | agent_id: "instance:c"}
    expect(Storage.repo(), :all, fn _ -> [a, b] end)
    expect(Storage.repo(), :all, fn _ -> [c] end)
    expect(Jido, :status, fn _, %{id: "instance:a"} -> status(:running, :active) end)

    assert {:ok, %{instances: [%{agent_id: "instance:b"}], next: "instance:b"}} =
             Runtime.list_agent_instances(
               definition_id: "review",
               definition_version: 1,
               work_state: :waiting,
               limit: 1
             )

    expect(Storage.repo(), :all, fn _ -> [c] end)

    assert {:ok, %{instances: [%{agent_id: "instance:c"}], next: nil}} =
             Runtime.list_agent_instances(after: "instance:b", limit: 1)

    expect(Jido, :status, fn _, _ -> {:error, :offline} end)
    assert %{work_state: :unknown} = Operations.observe(a)
    expect(Jido, :status, fn _, _ -> status(:idle, :passivated) end)
    expect(Jido, :turn_result, fn _, _, _ -> {:ok, turn(:committed)} end)
    assert %{work_state: :completed, last_outcome: "completed"} = Operations.observe(b)
  end

  test "malformed keys, bindings and filters cannot reach storage", %{owner: owner} do
    reject(&Jido.create_agent/4)
    repo = Storage.repo()
    reject(&repo.all/1)
    reject(&repo.one/1)

    for key <- ["", ":", "_bad", "a/b", "x y", <<255>>, nil, String.duplicate("x", 121)] do
      assert {:error, :invalid_instance_key} = Jidoka.create_agent_instance("review", key, @opts)
    end

    for opts <- [
          [],
          %{},
          [unknown: 1],
          [definition_version: 0],
          [definition_version: 1, state: self()],
          [definition_version: 1, state: %{pid: self()}]
        ] do
      assert {:error, :invalid_instance_options} =
               Jidoka.create_agent_instance("review", "a", opts)
    end

    for opts <- [
          [limit: 0],
          [limit: 101],
          [definition_id: <<255>>],
          [definition_version: -1],
          [after: "review"],
          [after: "instance:"],
          [work_state: "waiting"],
          [other: 1],
          %{}
        ] do
      assert {:error, :invalid_instance_page} = Jidoka.list_agent_instances(owner, opts)
    end

    assert {:error, :instance_not_found} = Jidoka.get_agent_instance(owner, "review")
    assert {:error, :forbidden} = Jidoka.get_agent_instance(nil, @id)
    assert {:error, :forbidden} = Jidoka.list_agent_instances(%{owner | id: "other"})
  end

  defp create, do: Jidoka.create_agent_instance("review", "queue:12", @opts)
end
