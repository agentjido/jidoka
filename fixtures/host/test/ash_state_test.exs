defmodule Pickle.AshStateTest do
  use ExUnit.Case, async: false
  alias Ecto.Adapters.SQL.Sandbox
  alias Pickle.{Job, JobAgent, Repo}

  def agents, do: [{"job", JobAgent}]

  setup do
    for repo <- Enum.uniq([Repo, Jidoka.Storage.repo()]) do
      owner = Sandbox.start_owner!(repo, shared: true)
      on_exit(fn -> Sandbox.stop_owner(owner) end)
    end

    Repo.query!(
      "CREATE TEMP TABLE jobs (id text PRIMARY KEY, state text NOT NULL, lock_version bigint NOT NULL)"
    )

    start_supervised!({Jidoka.Agents.Declarations, {__MODULE__, :pickle}})
    start_supervised!(Jidoka.Jido)
    :ok
  end

  test "the host can query committed state and restore a pinned instance" do
    a = create("one")
    b = create("two")
    run = JobAgent.run_signal!(%{input: "work"})

    if Jidoka.Storage.repo() == Repo do
      assert {:ok, %{"output" => "done"}} = Jidoka.run(a, run)
      stop_agent(a)
      assert :ok = stop_supervised(Jidoka.Jido)
      assert %{state: :done, lock_version: 2} = Ash.get!(Job, a)
      start_supervised!(Jidoka.Jido)
      assert {:ok, %{"output" => "done"}} = Jidoka.run(a, run)
      assert %{state: :done, lock_version: 2} = Ash.get!(Job, a)

      assert {:ok, %{"output" => "queued"}} =
               Jidoka.run(a, JobAgent.reset_signal!(%{input: "reset"}))

      assert %{state: :queued, lock_version: 3} = Ash.get!(Job, a)
      stop_agent(a)
    else
      assert {:error, {:run_failed, _}} = Jidoka.run(a, run)
      assert %{state: :queued, lock_version: 1} = Ash.get!(Job, a)
    end

    assert %{state: :queued, lock_version: 1} = Ash.get!(Job, b)
  end

  defp stop_agent(id) do
    assert :ok = Jido.stop_agent(Jidoka.Jido, id)

    # A checkpoint cleanup task can still own the shared sandbox connection.
    for pid <- Task.Supervisor.children(Jidoka.Jido.TaskSupervisor) do
      ref = Process.monitor(pid)

      assert_receive {:DOWN, ^ref, :process, ^pid, reason} when reason in [:normal, :noproc],
                     5_000
    end
  end

  defp create(key) do
    {:ok, id} = Jidoka.agent_instance_id(key)
    Ash.create!(Job, %{id: id})

    assert {:ok, %{agent_id: ^id}} =
             Jidoka.create_agent_instance("job", key, definition_version: 1)

    id
  end
end
