defmodule Jidoka.Runtime.AshBindingTest do
  use Jidoka.StorageCase, async: false

  alias JidokaTest.Agents.BoundJob
  alias JidokaTest.Job

  def agents, do: [{"bound-job", BoundJob}]

  test "a bound instance commits, replays once and resumes on the selected Repo" do
    Repo.query!(
      "CREATE TEMP TABLE fixture_jobs (id text PRIMARY KEY, state text NOT NULL, lock_version bigint NOT NULL)"
    )

    start_supervised!({Jidoka.Agents.Declarations, {__MODULE__, :fixture}})
    start_supervised!(Jidoka.Jido)

    {:ok, id} = Jidoka.agent_instance_id("job:1")
    Ash.create!(Job, %{id: id})

    assert {:ok, %{agent_id: ^id}} =
             Jidoka.create_agent_instance("bound-job", "job:1", definition_version: 1)

    signal = BoundJob.start_signal!(%{input: "run"})
    assert {:ok, result} = Jidoka.run(id, signal)
    assert %{state: :running, lock_version: 2} = Ash.get!(Job, id)

    :ok = Jido.stop_agent(Jidoka.Jido, id)
    restart_jido!()
    assert {:ok, ^result} = Jidoka.run(id, signal)
    assert %{state: :running, lock_version: 2} = Ash.get!(Job, id)
    assert {:ok, _} = Jidoka.run(id, BoundJob.finish_signal!(%{input: "finish"}))
    assert %{state: :queued, lock_version: 3} = Ash.get!(Job, id)
    :ok = Jido.stop_agent(Jidoka.Jido, id)
  end
end
