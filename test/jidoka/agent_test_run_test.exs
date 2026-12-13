defmodule Jidoka.AgentTestRunTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence.{Config, Store}
  alias ReqLLM.Context

  @agent "release-test-agent"
  @model "openai:gpt-4o-mini"
  @input "  Keep this input exactly.\n"

  setup do
    Mimic.set_mimic_global()
    owner = create_test_owner!()
    start_supervised!(Jidoka.Jido)
    start_supervised!(Jidoka.Runtime.test_run_child())

    assert {:ok, _agent} =
             Jidoka.create_chat_agent(%{
               "id" => @agent,
               "name" => "Release test",
               "prompt" => "Check the notes.",
               "model" => @model
             })

    %{owner: owner, request: %{id: Jido.Id.uuid7(), revision: 1, input: @input}}
  end

  test "workbench tests use the selected key and stop if the account is revoked", %{
    owner: owner,
    request: request
  } do
    attrs = %{"name" => "Checks", "model" => @model, "api_key" => "fixture-workbench"}
    assert {:ok, %{id: id}} = Jidoka.create_inference_connection(owner, attrs)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.revise_agent_fields(owner, @agent, 1, %{"inference_connection_id" => id})

    parent = self()

    Mimic.expect(ReqLLM, :generate_text, fn @model, context, opts ->
      send(parent, {:test_request, opts[:api_key]})

      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: @model,
         context: context,
         finish_reason: :stop,
         message: Context.assistant("Checked.")
       }}
    end)

    assert {:ok, _} = Jidoka.start_agent_test(owner, @agent, %{request | revision: 2})
    assert_receive {:test_request, "fixture-workbench"}, 5_000
    await_workers()
    assert {:ok, %{status: :succeeded}} = Jidoka.get_agent_test(owner, @agent, request.id)
    assert :ok = Jidoka.revoke_inference_connection(owner, id)
    Mimic.reject(ReqLLM, :generate_text, 3)
    retry = %{request | revision: 2, id: Jido.Id.uuid7()}
    assert {:ok, _} = Jidoka.start_agent_test(owner, @agent, retry)
    await_workers()
    assert {:ok, %{status: :failed}} = Jidoka.get_agent_test(owner, @agent, retry.id)
  end

  test "admits one worker per request and scopes results to the owner and Agent", %{
    owner: owner,
    request: request
  } do
    parent = self()

    Mimic.expect(ReqLLM, :generate_text, fn @model, context, _options ->
      send(parent, {:inference_started, self()})
      assert_receive {:finish, ^parent}, 3_000

      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: @model,
         context: context,
         finish_reason: :stop,
         message: Context.assistant("Checked.")
       }}
    end)

    assert {:ok, %{id: id, status: :running} = first} =
             Jidoka.start_agent_test(owner, @agent, request)

    assert_receive {:inference_started, inference}, 5_000
    assert {:ok, ^first} = Jidoka.start_agent_test(owner, @agent, request)

    assert {:error, :test_request_conflict} =
             Jidoka.start_agent_test(owner, @agent, %{request | input: "Different text"})

    assert {:error, :test_run_not_found} = Jidoka.get_agent_test(owner, "other-agent", id)
    assert {:error, :forbidden} = Jidoka.get_agent_test(%{owner | id: "other-owner"}, @agent, id)
    assert {:error, :forbidden} = Jidoka.start_agent_test({:agent, "operator"}, @agent, request)

    assert [worker] = Task.Supervisor.children(Jidoka.Runtime.TestRuns)
    ref = Process.monitor(worker)
    send(inference, {:finish, parent})
    assert_receive {:DOWN, ^ref, :process, ^worker, :normal}, 5_000

    assert {:ok, %{status: :succeeded, output: "Checked.", input: @input} = result} =
             Jidoka.get_agent_test(owner, @agent, id)

    assert {:ok, ^result} = Jidoka.start_agent_test(owner, @agent, request)

    assert {:error, {:agent_stream_conflict, 1}} =
             Jidoka.start_agent_test(owner, @agent, %{request | id: Jido.Id.uuid7(), revision: 2})
  end

  test "marks an interrupted run unknown and keeps the original input", %{
    owner: owner,
    request: request
  } do
    parent = self()

    Mimic.expect(ReqLLM, :generate_text, fn @model, _context, _options ->
      send(parent, {:inference_started, self()})

      receive do
        :finish -> {:error, :interrupted}
      end
    end)

    assert {:ok, %{id: id, turn_id: turn_id}} = Jidoka.start_agent_test(owner, @agent, request)
    assert_receive {:inference_started, _inference}, 5_000
    assert [worker] = Task.Supervisor.children(Jidoka.Runtime.TestRuns)
    ref = Process.monitor(worker)
    assert :ok = Task.Supervisor.terminate_child(Jidoka.Runtime.TestRuns, worker)
    assert_receive {:DOWN, ^ref, :process, ^worker, _reason}, 5_000
    agent = Jido.whereis_agent(Jidoka.Jido, "test-run-" <> turn_id)
    assert :ok = Jido.AgentServer.cancel_turn(agent, turn_id)
    assert :ok = Jido.stop_agent(Jidoka.Jido, "test-run-" <> turn_id)

    # Move the persisted start time past the outcome deadline.
    {:ok, config} = Config.open(Jidoka.Storage.checkpoint_adapter())
    key = "jidoka:runtime:test-run:v1:" <> id
    assert {:ok, bytes, condition} = Store.read(config.store, key)
    assert {:ok, record} = Config.decode(config, bytes)

    assert {:ok, bytes} =
             Config.encode(config, %{record | started_at: DateTime.add(record.started_at, -60)})

    assert :ok =
             Jidoka.Storage.compare_and_swap_checkpoints(config.store, [{key, condition, bytes}])

    assert {:ok, %{status: :unknown, input: @input, stage: :runtime} = unknown} =
             Jidoka.get_agent_test(owner, @agent, id)

    assert {:ok, ^unknown} = Jidoka.start_agent_test(owner, @agent, request)
    assert Task.Supervisor.children(Jidoka.Runtime.TestRuns) == []
  end

  test "shares room tests only in their Operator Chat and retains the expectation for reruns", %{
    owner: owner,
    request: request
  } do
    assert {:ok, _} =
             Jidoka.finish_onboarding(owner, "Operator", @model, probe: fn _ -> :ok end)

    assert {:ok, %{id: room}} = Jidoka.open_agent_chat(owner, "operator")
    assert {:ok, %{id: other_room}} = Jidoka.create_chat_group(owner, [{:agent, "operator"}])
    caller = self()

    Mimic.expect(ReqLLM, :generate_text, 2, fn @model, context, _opts ->
      assert %{role: :user, content: [%{text: @input}]} = List.last(Context.to_list(context))
      send(caller, :inference_seen)

      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: @model,
         context: context,
         finish_reason: :stop,
         message: Context.assistant("Checked.")
       }}
    end)

    request = Map.put(request, :expectation, "Approved")

    assert {:ok, %{id: original} = first} =
             Jidoka.start_operator_test(owner, room, @agent, request)

    assert {:ok, %{id: ^original}} = Jidoka.start_operator_test(owner, room, @agent, request)
    assert_receive :inference_seen, 5_000
    await_workers()

    assert {:ok,
            %{tests: [%{id: ^original, status: :failed, stage: :expectation, output: "Checked."}]}} =
             Jidoka.list_operator_tests(owner, room)

    assert {:error, _reason} = Jidoka.list_operator_tests(owner, other_room)
    assert {:error, _reason} = Jidoka.operator_test_results(other_room, original)

    assert {:ok, _} =
             Jidoka.revise_agent_fields(owner, @agent, 1, %{"prompt" => "Record approval."})

    rerun = %{id: Jido.Id.uuid7(), revision: 2, rerun_of: original}

    assert {:error, _reason} = Jidoka.start_operator_test(owner, other_room, @agent, rerun)

    assert {:ok, %{id: second, input: @input, expectation: "Approved", rerun_of: ^original}} =
             Jidoka.start_operator_test(owner, room, @agent, rerun)

    assert_receive :inference_seen, 5_000
    await_workers()

    assert {:ok, %{tests: [%{id: ^second, session_id: session}, %{id: ^original}]}} =
             Jidoka.list_operator_tests(owner, room)

    assert first.session_id != session
    assert {:error, :test_request_conflict} = Jidoka.start_agent_test(owner, @agent, request)
  end

  defp await_workers do
    for worker <- Task.Supervisor.children(Jidoka.Runtime.TestRuns) do
      ref = Process.monitor(worker)
      assert_receive {:DOWN, ^ref, :process, ^worker, _reason}, 5_000
    end
  end
end
