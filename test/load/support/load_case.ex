for file <-
      ~w(payload reply_action tool_action action_agent react_agent topology_agent offline_model observed_store) do
  Code.require_file(file <> ".ex", __DIR__)
end

defmodule JidokaTest.Load.Case do
  @moduledoc false

  use ExUnit.CaseTemplate

  import Mimic

  alias Jido.{AgentServer, Session, Signal}
  alias Jido.AgentServer.TurnResult
  alias Jidoka.Agents.Catalog
  alias Jidoka.Runtime
  alias Jidoka.Runtime.{SessionStore, SessionTurn}

  alias JidokaTest.Load.{ActionAgent, ObservedStore, OfflineModel, Payload, ReActAgent}
  alias JidokaTest.Load.{ReplyAction, ToolAction, TopologyAgent}

  @instance Jidoka.Jido
  @window 32
  @checkpoints [1, @window, 100, 250, 500, 1_000, 2_500, 5_000, 7_500]
  @families [:session, :agent, :execution, :other]
  @react_context %{max_messages: 8, max_bytes: 32_768}

  using do
    quote do
      import JidokaTest.Load.Case, only: [run!: 2]

      @moduletag timeout: :infinity

      if System.get_env("JIDOKA_LOAD") != "1" do
        @moduletag skip: "Set JIDOKA_LOAD=1 to run the load suite."
      end
    end
  end

  def run!(scenario, rounds) do
    Jidoka.StorageCase.setup_sandbox(%{async: false})

    store = ObservedStore.new()
    configure_stubs(scenario, store)
    start_supervised!({@instance, persistence: store})

    address = start_agent(scenario)
    members = members(scenario, address)
    session = run_windows(scenario, rounds, address, members, store)
    verify_restore(scenario, rounds, address, members, session, store)
  end

  def next_turn!(inactive) do
    Jidoka.StorageCase.setup_sandbox(%{async: false})
    store = ObservedStore.new()
    assert elem(store, 1)[:backend] == :memory
    assert react_history() == "window"
    configure_stubs(:react, store)
    start_supervised!({@instance, persistence: store})
    address = start_agent(:react)

    # Make a complete exchange, including a tool round. Keep the last eight
    # exchanges identical for every depth. Only older history changes.
    {_, sample} = run_round!(:react, 1, Session.new(), address, [], store)
    ObservedStore.discard_fixture_session(store, sample.id)

    for _ <- List.duplicate(:inactive, inactive) do
      idle = seed_history!(address.id, sample, 1)
      assert {:ok, ^idle} = Runtime.get_session(idle.id)
    end

    selected =
      for depth <- [8, 16, 64, 256] do
        {trials, windows} = Enum.unzip(for _ <- 1..5, do: trial!(address, sample, depth, store))

        metrics =
          Map.new(hd(trials), fn {name, _} ->
            values = Enum.map(trials, &Map.fetch!(&1, name))
            {name, %{p50: percentile(values, 0.5), p95: percentile(values, 0.95)}}
          end)

        emit(store, :react, :next_turn, %{
          prior: depth,
          inactive: inactive,
          trials: length(trials),
          metrics: metrics
        })

        Enum.uniq(windows)
      end

    assert [[_]] = Enum.uniq(selected)
  end

  defp seed_history!(agent, sample, depth) do
    entries =
      for offset <- depth..1//-1, item <- sample.thread.entries do
        refs =
          item.refs
          |> Map.drop([:run_id, :request_id])
          |> Map.merge(%{"run_id" => "run-#{offset}", "request_id" => "request-#{offset}"})

        %{item | id: "copy-#{offset}-#{item.id}", refs: refs}
      end

    empty = Session.new()
    base = Session.append(empty, entries)
    assert {:ok, write} = SessionStore.prepare(agent, empty, "fixture")
    assert :ok = SessionStore.append(write, "fixture", base)
    base
  end

  defp trial!(address, sample, depth, store) do
    base = seed_history!(address.id, sample, depth)
    signal = request(:react, Payload.input(2, 0))
    {validate, {:ok, ^base}} = :timer.tc(fn -> Session.decode(base) end)

    {select, {:ok, selected}} =
      :timer.tc(fn -> SessionTurn.for_submission(base, signal, turn_options(:react)) end)

    roles = Enum.map(selected.thread.entries, & &1.payload["role"])
    assert "tool" in roles
    assert Enum.count(roles, &(&1 == "user")) == Enum.count(roles, &(&1 == "tool"))

    {hash, _} =
      :timer.tc(fn ->
        :crypto.hash(:sha256, :erlang.term_to_iovec(base.thread.entries, [:deterministic]))
      end)

    {append, _} = :timer.tc(fn -> Session.append(base, sample.thread.entries) end)
    before = ObservedStore.snapshot(store)
    {:reductions, r0} = Process.info(self(), :reductions)
    {elapsed, next} = run_round!(:react, 2, base, address, [], store)
    {:reductions, r1} = Process.info(self(), :reductions)
    delta = store_delta(before, ObservedStore.snapshot(store))
    {restore, {:ok, ^next}} = :timer.tc(fn -> Runtime.get_session(next.id) end)
    assert Enum.take(next.thread.entries, base.thread.rev) == base.thread.entries
    assert Enum.count(next.thread.entries, &(&1.payload["role"] == "tool")) == depth + 1
    ObservedStore.discard_fixture_session(store, base.id)

    metrics = %{
      validate_us: validate,
      selection_us: select,
      hash_us: hash,
      append_us: append,
      next_us: elapsed,
      restore_us: restore,
      caller_reductions: r1 - r0,
      reads: Enum.sum(for {_, m} <- delta, do: m[:reads] || 0),
      write_bytes: Enum.sum(for {_, m} <- delta, do: m[:write_bytes] || 0)
    }

    {metrics, Enum.map(selected.thread.entries, & &1.id)}
  end

  defp configure_stubs(scenario, store) do
    Mimic.copy(Jidoka.Storage)
    Mimic.set_mimic_global()
    stub(Jidoka.Storage, :checkpoint_adapter, fn -> store end)

    %{entries: existing} = Catalog.open()

    extra =
      for {id, kind, target} <- [
            {"load/action", "agent", ActionAgent},
            {"load/react", "agent", ReActAgent},
            {"load/topology", "agent", TopologyAgent},
            {"load/reply", "action", ReplyAction},
            {"load/tool", "action", ToolAction},
            {"load/counter-schema", "schema", Jido.Agent.definition(ActionAgent).schema},
            {"load/workers", "atom", :workers}
          ] do
        %{id: id, vsn: 1, kind: kind, target: target, label: id, description: "Load fixture"}
      end

    entries = existing ++ extra
    targets = Map.new(entries, &{{&1.id, &1.vsn}, &1.target})
    registry = Jido.Catalog.from_targets!(Catalog, :jidoka, targets)
    stub(Catalog, :open, fn -> %{entries: entries, registry: registry} end)

    %{target: module} = Enum.find(extra, &(&1.id == "load/#{scenario}"))
    assert {:ok, _} = Jido.Codec.encode(Jido.Agent.definition(module), catalog: registry)

    if scenario == :react do
      stub(ReqLLM, :generate_text, &OfflineModel.generate_text/3)

      stub(ReqLLM, :stream_text, fn _model, _prompt, _options ->
        flunk("The offline ReAct fixture must use generate_text.")
      end)
    end
  end

  defp start_agent(scenario) do
    id = "load-#{scenario}"
    template = %{"id" => "load/#{scenario}", "vsn" => 1}
    document = JidokaTest.DefinitionFixtures.document(id, "Load fixture", template)

    assert {:ok, %{id: ^id, definition_version: 1}} = Jidoka.create_agent(document)
    assert {:ok, address} = Jido.agent_address(@instance, id)
    assert {:ok, %{residency: :active}} = Runtime.activate_agent(id, definition_version: 1)
    assert {:ok, worker} = Jido.resolve_agent(@instance, address)
    assert :ok = AgentServer.await_ready(worker)

    address
  end

  defp members(:topology, root) do
    for slot <- 1..3 do
      address = %{root | id: "#{root.id}/$topology/workers/#{slot}/initial"}
      assert {:ok, pid} = Jido.resolve_agent(@instance, address)
      assert :ok = AgentServer.await_ready(pid)
      address
    end
  end

  defp members(_, _root), do: []

  defp run_windows(scenario, rounds, address, members, store) do
    # Isolate individual Turns in the short history comparison.
    samples = if {scenario, rounds} == {:react, 16}, do: [7, 8, 15], else: []

    checkpoints =
      [rounds - @window, rounds | samples ++ @checkpoints]
      |> Enum.filter(&(&1 > 0 and &1 <= rounds))
      |> Enum.uniq()
      |> Enum.sort()

    turns_per_round = length(members) + 1
    baseline = ObservedStore.snapshot(store)

    {session, _, _, windows} =
      Enum.reduce(checkpoints, {Session.new(), 0, baseline, %{}}, fn last,
                                                                     {session, done, before,
                                                                      windows} ->
        {times, session} =
          Enum.map_reduce((done + 1)..last, session, fn round, session ->
            run_round!(scenario, round, session, address, members, store)
          end)

        after_window = ObservedStore.snapshot(store)
        operations = store_delta(before, after_window)
        turns = (last - done) * turns_per_round

        emit(store, scenario, :window, %{
          first_round: done + 1,
          last_round: last,
          committed_turns: turns,
          fixture_payload_bytes: turns * Payload.bytes_per_turn(scenario),
          turn_calls_us: Enum.sum(times),
          round_p50_us: percentile(times, 0.50),
          round_p95_us: percentile(times, 0.95),
          store: operations,
          retained: retained(after_window),
          memory: memory(address, members)
        })

        {session, last, after_window, Map.put(windows, last, after_window)}
      end)

    {session, baseline, windows}
  end

  defp run_round!(scenario, round, session, address, members, store) do
    input = Payload.input(round, 0)
    signal = request(scenario, input)
    turn_opts = turn_options(scenario)

    {root_us, result} =
      :timer.tc(fn -> Runtime.run_turn(address.id, session, signal, turn_opts) end)

    session =
      case result do
        {:ok, %{turn: turn, session: next}} ->
          assert_turn!(turn, signal, address, input, scenario, round)
          next

        {:error, reason} ->
          flunk("Round #{round}, #{address.id}: #{failure(reason)}")
      end

    member_us =
      for {member, slot} <- Enum.with_index(members, 1) do
        input = Payload.input(round, slot)
        signal = request(:action, input)

        {us, result} =
          :timer.tc(fn -> Jido.call(@instance, member, signal, turn_id: signal.id) end)

        assert {:ok, turn} = result
        assert_turn!(turn, signal, member, input, :action, round)
        us
      end

    {root_us + Enum.sum(member_us), session}
  rescue
    error ->
      emit(store, scenario, :failed, %{round: round, store: ObservedStore.snapshot(store)})
      reraise error, __STACKTRACE__
  end

  defp turn_options(:react) do
    case react_history() do
      "window" ->
        [max_session_bytes: 65_536]

      "full" ->
        []

      other ->
        raise ArgumentError, "Expected JIDOKA_LOAD_HISTORY=window or full, got #{inspect(other)}"
    end
  end

  defp turn_options(_action), do: [action_history: :none]

  defp react_history, do: System.get_env("JIDOKA_LOAD_HISTORY", "window")

  defp request(:react, input),
    do:
      Signal.new!("jido.ai.request", %{input: input, stream: false, context: @react_context},
        source: "/load/react"
      )

  defp request(_action, input),
    do: Signal.new!("load.action.request", %{input: input}, source: "/load/action")

  defp assert_turn!(turn, signal, address, input, scenario, round) do
    if turn.status != :committed do
      flunk("Round #{round}, #{address.id}: #{failure({:turn_not_committed, turn})}")
    end

    assert %TurnResult{turn_id: id, agent_address: ^address, reply: %Signal{data: data}} = turn
    assert id == signal.id

    if scenario == :react do
      assert field(data, :status) in [:completed, "completed"],
             "ReAct failed in round #{round}: #{inspect(field(data, :error), limit: 8, printable_limit: 400)}"

      assert field(data, :tool_calls) == 1
      assert field(data, :tool_rounds) == 1
      assert field(data, :tool_errors) == 0
    else
      assert field(field(data, :state), :completed) == round
    end

    assert field(data, :output) == Payload.reply(input)
  end

  defp verify_restore(scenario, rounds, address, members, {session, baseline, windows}, store) do
    started = System.monotonic_time(:microsecond)
    assert {:ok, pid} = Jido.resolve_agent(@instance, address)
    assert :ok = Jido.stop_agent(@instance, pid)
    assert Jido.resident_agent_count(@instance) == 0

    Jidoka.StorageCase.restart_jido!(persistence: store)

    assert {:ok, saved} = Runtime.get_session(session.id)
    assert saved.id == session.id
    assert saved.thread.id == session.thread.id
    assert saved.status == :open
    assert Jido.resident_agent_count(@instance) == 0

    assert {:ok, %{residency: :active}} =
             Runtime.activate_agent(address.id, definition_version: 1)

    assert members(scenario, address) == members
    assert Jido.resident_agent_count(@instance) == length(members) + 1
    elapsed = System.monotonic_time(:microsecond) - started

    if scenario != :react do
      for restored <- [address | members] do
        assert {:ok, pid} = Jido.resolve_agent(@instance, restored)
        assert AgentServer.snapshot(pid).agent.state.completed == rounds
      end
    end

    after_restore = ObservedStore.snapshot(store)
    before_restore = Map.fetch!(windows, rounds)

    emit(store, scenario, :restore, %{
      rounds: rounds,
      elapsed_us: elapsed,
      store: store_delta(before_restore, after_restore),
      retained: retained(after_restore)
    })

    assert_history(scenario, saved, rounds)
    assert_budget(scenario, rounds, length(members) + 1, baseline, windows, store)
  end

  defp assert_history(scenario, session, rounds) do
    entries = session.thread.entries
    users = for %{payload: %{"role" => "user"} = payload} <- entries, do: payload
    assert Enum.map(users, &message_text/1) == Enum.map(1..rounds, &Payload.input(&1, 0))

    assistants =
      for %{payload: %{"role" => "assistant"} = payload} <- entries,
          text = message_text(payload),
          text != "",
          do: text

    assert assistants == Enum.map(1..rounds, &Payload.reply(Payload.input(&1, 0)))

    if scenario == :react do
      tools = for %{payload: %{"role" => "tool"} = payload} <- entries, do: payload["output"]

      assert length(tools) == rounds

      for {output, round} <- Enum.with_index(tools, 1) do
        assert output == %{"data" => Payload.tool(Payload.input(round, 0))},
               "The saved tool result differs in round #{round}."
      end
    end
  end

  defp assert_budget(:react, 16, _agents, _baseline, windows, _store) do
    if react_history() == "window" do
      early = store_delta(windows[7], windows[8])
      late = store_delta(windows[15], windows[16])

      for family <- [:agent, :execution, :session] do
        assert late[family].write_bytes <= early[family].write_bytes * 1.1 + 2_048,
               "Unexpected growth in #{family} writes between Turns 8 and 16"
      end
    end
  end

  defp assert_budget(scenario, rounds, agents, baseline, windows, store)
       when rounds > @window * 2 do
    early = Map.fetch!(windows, @window)
    before_late = Map.fetch!(windows, rounds - @window)
    late = Map.fetch!(windows, rounds)
    early_io = store_delta(baseline, early)
    late_io = store_delta(before_late, late)

    violations =
      for family <- @families,
          metric <- [:read_bytes, :write_bytes],
          early_bytes = get_in(early_io, [family, metric]) || 0,
          late_bytes = get_in(late_io, [family, metric]) || 0,
          budget = 2 * early_bytes + @window * agents * 2_048,
          late_bytes > budget do
        %{
          family: family,
          metric: metric,
          early_bytes: early_bytes,
          late_bytes: late_bytes,
          budget: budget
        }
      end

    emit(store, scenario, :budget, %{rounds: rounds, violations: violations})

    if System.get_env("JIDOKA_LOAD_MODE") != "baseline" do
      assert violations == [], "Late windows must stay within the per-family byte budgets."
    end
  end

  defp assert_budget(_scenario, _rounds, _agents, _baseline, _windows, _store), do: :ok

  defp store_delta(before, after_window) do
    Map.new(after_window, fn {family, metrics} ->
      operations = Map.drop(metrics, [:records, :retained_bytes])

      {family,
       Map.new(operations, fn {key, n} -> {key, n - (get_in(before, [family, key]) || 0)} end)}
    end)
  end

  defp retained(snapshot),
    do:
      Map.new(snapshot, fn {family, metrics} ->
        {family, Map.take(metrics, [:records, :retained_bytes])}
      end)

  defp memory(root, members) do
    workers =
      for address <- [root | members],
          {:ok, pid} <- [Jido.resolve_agent(@instance, address)],
          {:memory, bytes} <- [Process.info(pid, :memory)],
          do: bytes

    %{agent_process_bytes: Enum.sum(workers), vm_binary_bytes: :erlang.memory(:binary)}
  end

  defp percentile(values, fraction),
    do: values |> Enum.sort() |> Enum.at(ceil(length(values) * fraction) - 1)

  defp emit({ObservedStore, opts}, scenario, stage, data) do
    report = Map.merge(data, %{scenario: scenario, stage: stage, backend: opts[:backend]})
    report = if scenario == :react, do: Map.put(report, :history, react_history()), else: report
    IO.puts("JIDOKA_LOAD " <> Jason.encode!(report))
  end

  defp failure({:turn_not_committed, %TurnResult{} = turn}),
    do: inspect(Map.take(turn, [:status, :turn_id, :error]), limit: 8, printable_limit: 400)

  defp failure(reason), do: inspect(reason, limit: 8, printable_limit: 400)

  defp field(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp message_text(%{"text" => text}), do: text
  defp message_text(%{"content" => text}) when is_binary(text), do: text

  defp message_text(%{"content" => parts}) when is_list(parts),
    do: Enum.map_join(parts, &(&1["text"] || ""))

  defp message_text(_payload), do: ""
end
