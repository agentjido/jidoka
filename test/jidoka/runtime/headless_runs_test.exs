defmodule Jidoka.Runtime.HeadlessRunsTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jidoka.Runtime
  alias Jidoka.Storage
  alias Jido.Persistence.{Config, Store}
  alias JidokaTest.DefinitionFixtures

  @agent "run-history-agent"
  @other "another-run-history-agent"

  setup do
    start_supervised!(Jidoka.Jido)

    for id <- [@agent, @other] do
      document =
        DefinitionFixtures.document(id, "Run History", %{
          "id" => "fixture/action-session",
          "vsn" => 1
        })

      assert {:ok, _revision} = Jidoka.create_agent(document)
    end

    :ok
  end

  test "notifies the calling process only for a new run of the selected Agent" do
    assert :ok = JidokaLink.agents({:subscribe_runs, @agent})
    assert {:ok, %{runs: [], next: nil}} = JidokaLink.agents({:list_runs, @agent, limit: 8})

    signal = request("fixture.session.request")
    turn = signal.id
    assert {:ok, _outcome} = Runtime.run_headless(@other, signal)
    refute_received {:jidoka, :agent_run_saved, @other, _turn}
    assert {:ok, %{runs: [], next: nil}} = JidokaLink.agents({:list_runs, @agent, limit: 8})

    subscriber = self()

    start_supervised!(
      {Task, fn -> send(subscriber, {:run_finished, Runtime.run_headless(@agent, signal)}) end},
      restart: :temporary
    )

    assert_receive {:jidoka, :agent_run_saved, @agent, ^turn}, 5_000

    assert {:ok, %{runs: [run], next: nil}} = JidokaLink.agents({:list_runs, @agent, limit: 8})
    assert_receive {:run_finished, {:ok, %{"session_id" => session_id} = outcome}}, 5_000
    assert {:ok, session} = Runtime.get_session(session_id)

    assert run == %{
             session_id: session_id,
             agent_id: @agent,
             turn_id: turn,
             status: "completed",
             updated_at: session.updated_at
           }

    assert is_integer(run.updated_at)
    assert {:ok, ^outcome} = Runtime.run_headless(@agent, signal)
    refute_received {:jidoka, :agent_run_saved, @agent, ^turn}
  end

  test "lists saved successes and failures after a Runtime restart with the existing cursor" do
    success = request("fixture.session.request")
    failure = request("fixture.session.unrouted")
    success_turn = success.id
    failure_turn = failure.id

    assert {:ok, %{"status" => "completed"}} = Runtime.run_headless(@agent, success)
    assert :ok = JidokaLink.agents({:subscribe_runs, @agent})
    refute_receive {:jidoka, :agent_run_saved, @agent, ^success_turn}

    assert {:ok, %{"status" => failure_status}} = Runtime.run_headless(@agent, failure)
    assert failure_status != "completed"
    assert_receive {:jidoka, :agent_run_saved, @agent, ^failure_turn}

    restart_jido!()

    assert {:ok,
            %{runs: [%{turn_id: ^failure_turn, status: ^failure_status} = latest], next: next}} =
             JidokaLink.agents({:list_runs, @agent, limit: 1})

    assert {:ok, %{next: ^next}} = Runtime.headless_sessions(@agent, limit: 1)
    assert is_binary(next)

    assert {:ok, %{runs: [%{turn_id: ^success_turn, status: "completed"} = older], next: nil}} =
             JidokaLink.agents({:list_runs, @agent, limit: 1, after: next})

    assert latest.updated_at >= older.updated_at

    assert {:error, :invalid_session_page} =
             JidokaLink.agents({:list_runs, @other, limit: 1, after: next})
  end

  test "a damaged middle row fails the page and the same cursor works after repair" do
    for _ <- 1..3 do
      assert {:ok, _} = Jidoka.run(@agent, request("fixture.session.request"))
    end

    assert {:ok, %{sessions: [first], next: cursor}} = Runtime.headless_sessions(@agent, limit: 1)
    assert {:ok, %{sessions: [middle, last]}} = Runtime.headless_sessions(@agent, after: cursor)
    assert {:ok, records} = Storage.checkpoint_records()

    [_, %{key: key}, _] =
      Enum.filter(records, &String.starts_with?(&1.key, "jidoka:runtime:headless:"))

    assert {:ok, config} = Config.open(Storage.checkpoint_adapter())
    assert {:ok, bytes, _} = Store.read(config.store, key)

    for wrong <- [%{middle | agent_id: @other}, Map.delete(middle, :status), first] do
      assert {:ok, encoded} = Config.encode(config, wrong)
      replace_row(config, key, encoded)
      assert {:error, :invalid_run_history} = Runtime.headless_sessions(@agent, after: cursor)
    end

    replace_row(config, key, "broken")

    assert {:error, :invalid_run_history} =
             Runtime.headless_sessions(@agent, after: cursor, limit: 1)

    replace_row(config, key, bytes)
    restart_jido!()

    assert {:ok, %{sessions: [^middle, ^last], next: nil}} =
             Runtime.headless_sessions(@agent, after: cursor)
  end

  defp replace_row(config, key, bytes) do
    {:ok, _, token} = Store.read(config.store, key)
    assert :ok = Storage.compare_and_swap_checkpoints(config.store, [{key, token, bytes}])
  end

  defp request(type), do: Signal.new!(type, %{input: "Run locally"}, source: "/fixture")
end
