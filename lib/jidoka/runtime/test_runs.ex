defmodule Jidoka.Runtime.TestRuns do
  @moduledoc false

  alias Jido.{Agent, AgentServer, Id, Session, Signal}
  alias Jido.AgentServer.{Pending, TurnResult}
  alias Jido.Persistence.{Config, Store}
  alias Jidoka.{Agents, Storage}
  alias Jidoka.Runtime.SessionTurn

  @instance Jidoka.Jido
  @prefix "jidoka:runtime:test-run:v1:"
  @chat_prefix "jidoka:runtime:chat-tests:v1:"
  @chat_page_size 12
  @turn_timeout 30_000
  @run_timeout 45_000
  @request_fields ~w(owner_id agent_id revision input rerun_of room_id expectation)a

  @doc "Returns the child specification for the supervisor that runs isolated tests."
  def child_spec, do: {Task.Supervisor, name: __MODULE__}

  @doc "Starts a test for a saved Agent revision or returns the result for a repeated request."
  def start(owner, agent, %{id: id, revision: revision} = attrs)
      when is_binary(id) and is_integer(revision) and revision > 0 do
    with true <- Id.uuid7?(id),
         {:ok, config} <- Config.open(Storage.checkpoint_adapter()),
         {:ok, input, rerun_of, expectation} <- run_input(config, owner, agent, revision, attrs) do
      request = %{
        owner_id: owner,
        agent_id: agent,
        revision: revision,
        input: input,
        rerun_of: rerun_of
      }

      request = if attrs[:room_id], do: Map.put(request, :room_id, attrs.room_id), else: request
      request = if expectation, do: Map.put(request, :expectation, expectation), else: request

      case read(config, id) do
        {:ok, _, _} -> repeat(config, id, request)
        {:error, :not_found} -> reserve(config, id, request)
        {:error, _reason} = error -> error
      end
    else
      false -> {:error, :invalid_test_request}
      {:error, _reason} = error -> error
    end
  end

  def start(_owner, _agent, _attrs), do: {:error, :invalid_test_request}

  @doc "Reads a test run for the given owner and Agent."
  def get(owner, agent, id) when is_binary(id) do
    with true <- Id.uuid7?(id),
         {:ok, config} <- Config.open(Storage.checkpoint_adapter()) do
      owned_run(config, owner, agent, id)
    else
      false -> {:error, :test_run_not_found}
      {:error, _reason} = error -> error
    end
  end

  def get(_owner, _agent, _id), do: {:error, :test_run_not_found}

  @doc "Reads an isolated test run for the given owner and Chat."
  def get_chat_test(owner, room, id) when is_binary(id) do
    with true <- Id.uuid7?(id),
         {:ok, config} <- Config.open(Storage.checkpoint_adapter()) do
      owned_chat_run(config, owner, room, id)
    else
      _unavailable -> {:error, :test_run_not_found}
    end
  end

  def get_chat_test(_owner, _room, _id), do: {:error, :test_run_not_found}

  @doc "Lists isolated tests for the given owner and Chat, newest first."
  def list_chat_tests(owner, room, cursor) do
    prefix = chat_prefix(room)

    with true <- is_nil(cursor) or (is_binary(cursor) and String.starts_with?(cursor, prefix)),
         {:ok, config} <- Config.open(Storage.checkpoint_adapter()),
         {:ok, entries, next} <- Storage.checkpoint_page(prefix, cursor, @chat_page_size) do
      tests =
        for {_key, id} <- entries,
            {:ok, run} <- [owned_chat_run(config, owner, room, id)],
            do: run

      {:ok, %{tests: tests, next: next}}
    else
      _unavailable -> {:error, :test_run_storage_error}
    end
  end

  defp run_input(config, owner, agent, revision, %{rerun_of: id} = attrs) when is_binary(id) do
    with true <- Id.uuid7?(id),
         {:ok, %{agent_id: ^agent} = previous} <-
           rerun_source(config, owner, agent, id, attrs[:room_id]) do
      case previous do
        %{status: :failed, revision: before} when revision > before ->
          {:ok, previous.input, id, previous[:expectation]}

        %{status: :unknown, revision: before} when revision >= before ->
          {:ok, previous.input, id, previous[:expectation]}

        %{status: status} when status in [:failed, :unknown] ->
          {:error, :test_revision_required}

        _other ->
          {:error, :test_run_not_retryable}
      end
    else
      false -> {:error, :test_run_not_found}
      {:ok, _different_agent} -> {:error, :test_run_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp run_input(_config, _owner, _agent, _revision, %{input: input} = attrs)
       when is_binary(input) and byte_size(input) in 1..16_000 do
    with true <- String.valid?(input) and String.trim(input) != "",
         {:ok, expected} <- expectation(attrs[:expectation]) do
      {:ok, input, nil, expected}
    else
      false -> {:error, :invalid_test_input}
      {:error, _reason} = error -> error
    end
  end

  defp run_input(_config, _owner, _agent, _revision, _attrs), do: {:error, :invalid_test_input}

  defp expectation(value) when value in [nil, ""], do: {:ok, nil}

  defp expectation(value) when is_binary(value) and byte_size(value) <= 1_000 do
    if String.valid?(value) and String.trim(value) != "",
      do: {:ok, value},
      else: {:error, :invalid_test_expectation}
  end

  defp expectation(_value), do: {:error, :invalid_test_expectation}

  defp rerun_source(config, owner, agent, id, nil), do: owned_run(config, owner, agent, id)
  defp rerun_source(config, owner, _agent, id, room), do: owned_chat_run(config, owner, room, id)

  defp reserve(config, id, request) do
    with {:ok, %{definition_version: version, document: document} = revision} <-
           Agents.get(request.agent_id),
         :ok <- verify_revision(version, request.revision),
         {:ok, %{model: model}} <- Agents.test_profile(document) do
      run =
        Map.merge(request, %{
          id: id,
          model: model,
          turn_id: Id.uuid7(),
          session_id: Session.new().id,
          status: :running,
          started_at: DateTime.utc_now()
        })

      case write(config, run, :not_found) do
        :ok -> launch(config, run, Map.get(revision, :inference_connection_id))
        {:error, :conflict} -> repeat(config, id, request)
        {:error, _reason} = error -> error
      end
    end
  end

  defp verify_revision(version, version), do: :ok
  defp verify_revision(current, _selected), do: {:error, {:agent_stream_conflict, current}}

  defp launch(config, run, selected) do
    case Task.Supervisor.start_child(__MODULE__, fn ->
           finish(config, run, execute(run, selected))
         end) do
      {:ok, _pid} ->
        {:ok, public(run)}

      {:error, _reason} ->
        finish(config, run, failed(:runtime, "Jidoka could not start the test."))
    end
  catch
    :exit, _reason -> finish(config, run, failed(:runtime, "Jidoka could not start the test."))
  end

  defp execute(run, selected) do
    with {:ok, definition} <- Agents.load_definition(run.agent_id, run.revision),
         {:ok, agent} <- Agent.instantiate(definition, id: "test-run-" <> run.turn_id),
         {:ok, worker} <-
           Jido.start_agent(@instance, agent,
             persistence: false,
             idle_timeout: @run_timeout,
             idle_policy: :stop
           ) do
      try do
        run_turn(worker, run, selected)
      after
        AgentServer.cancel_turn(worker, run.turn_id)
        Jido.stop_agent(@instance, worker)
      end
    else
      {:error, _reason} -> failed(:runtime, "Jidoka could not load the test Agent.")
    end
  rescue
    _error -> unknown()
  catch
    :exit, _reason -> unknown()
  end

  defp run_turn(worker, run, selected) do
    session = Session.new(id: run.session_id)

    signal =
      Signal.new!("jido.ai.request", %{input: run.input, stream: false},
        source: "/jidoka/test-run",
        id: run.turn_id
      )

    context =
      session
      |> SessionTurn.context(signal, :none)
      |> Map.put(
        :jido_ai_inference_client,
        Application.get_env(:jidoka, :inference_client, Jidoka.Inference.Client)
      )

    with {:ok, context} <-
           Jidoka.Inference.bind_context(run.agent_id, run.revision, context, selected),
         :ok <- AgentServer.await_ready(worker),
         %Pending{} = pending <-
           AgentServer.submit(worker, signal, turn_id: run.turn_id, context: context) do
      outcome(AgentServer.await(pending, @turn_timeout), run)
    else
      _error -> failed(:runtime, "The test Agent did not accept the input.")
    end
  end

  defp outcome(
         {:ok,
          %TurnResult{
            status: :committed,
            turn_id: turn,
            reply: %Signal{
              type: "jido.ai.response",
              data: %{session_id: session, request_id: turn} = data
            }
          }},
         %{turn_id: turn, session_id: session} = run
       ) do
    case data do
      %{status: :completed, output: output} when is_binary(output) and byte_size(output) > 0 ->
        check_output(String.byte_slice(output, 0, 16_000), run[:expectation])

      %{reason_code: :model, model_attempts: attempts} ->
        category = get_in(List.last(attempts) || %{}, [:outcome, :category])
        failed(:inference, model_reason(category))

      %{reason_code: :limits} ->
        failed(:inference, "The Agent reached an inference limit.")

      _other ->
        failed(:response, "The Agent did not return a text reply.")
    end
  end

  defp outcome({:ok, %TurnResult{status: status}}, _run) when status in [:timed_out, :uncertain],
    do: unknown()

  defp outcome({:error, _reason}, _run), do: unknown()
  defp outcome(_result, _run), do: failed(:runtime, "The Agent Turn could not finish.")

  defp check_output(output, nil), do: %{status: :succeeded, output: output}

  defp check_output(output, expected) do
    if String.contains?(output, expected),
      do: check_output(output, nil),
      else:
        Map.put(
          failed(:expectation, "The reply did not contain the expected text."),
          :output,
          output
        )
  end

  defp model_reason(:timeout), do: "The model request timed out."
  defp model_reason(:rate_limit), do: "The provider limited the request rate."
  defp model_reason(:unavailable), do: "The model provider was unavailable."
  defp model_reason(:overloaded), do: "The model provider was overloaded."

  defp model_reason(_category),
    do: "The model request failed. Check the model and provider settings."

  defp failed(stage, reason), do: %{status: :failed, stage: stage, reason: reason}

  defp unknown,
    do: %{status: :unknown, stage: :runtime, reason: "Jidoka could not confirm the Turn outcome."}

  defp finish(config, %{id: id, status: :running} = run, result) do
    case read(config, id) do
      {:ok, ^run, condition} ->
        terminal = Map.merge(run, Map.put(result, :finished_at, DateTime.utc_now()))
        with :ok <- write(config, terminal, condition), do: {:ok, public(terminal)}

      {:ok, terminal, _condition} ->
        {:ok, public(terminal)}

      {:error, _reason} = error ->
        error
    end
  end

  defp owned_run(config, owner, agent, id) do
    case read(config, id) do
      {:ok, %{owner_id: ^owner, agent_id: ^agent} = run, _condition} ->
        visible_run(config, run)

      {:ok, _run, _condition} ->
        {:error, :test_run_not_found}

      {:error, :not_found} ->
        {:error, :test_run_not_found}

      {:error, _reason} = error ->
        error
    end
  end

  defp repeat(config, id, request) do
    with {:ok, run, _condition} <- read(config, id) do
      if Map.take(run, @request_fields) == request,
        do: visible_run(config, run),
        else: {:error, :test_request_conflict}
    end
  end

  defp owned_chat_run(config, owner, room, id) do
    case read(config, id) do
      {:ok, %{owner_id: ^owner, room_id: ^room} = run, _condition} -> visible_run(config, run)
      _unavailable -> {:error, :test_run_not_found}
    end
  end

  defp visible_run(config, %{status: :running} = run) do
    if DateTime.diff(DateTime.utc_now(), run.started_at, :millisecond) >= @run_timeout do
      case finish(config, run, unknown()) do
        {:error, :conflict} -> owned_run(config, run.owner_id, run.agent_id, run.id)
        result -> result
      end
    else
      {:ok, public(run)}
    end
  end

  defp visible_run(_config, run), do: {:ok, public(run)}

  defp public(run), do: Map.delete(run, :owner_id)

  defp read(config, id) do
    with {:ok, bytes, condition} <- Store.read(config.store, @prefix <> id),
         {:ok, %{id: ^id} = run} <- Config.decode(config, bytes) do
      {:ok, run, condition}
    else
      {:error, :not_found} = error -> error
      _error -> {:error, :test_run_storage_error}
    end
  end

  defp write(config, run, condition) do
    with {:ok, bytes} <- Config.encode(config, run),
         writes = [{@prefix <> run.id, condition, bytes}],
         :ok <-
           Storage.compare_and_swap_checkpoints(
             config.store,
             add_chat_index(writes, run, condition)
           ) do
      :ok
    else
      {:error, :conflict} = error -> error
      _error -> {:error, :test_run_storage_error}
    end
  end

  defp add_chat_index(writes, %{room_id: room} = run, :not_found) do
    # Fixed-width inverse time gives newest-first pages with the ID as the tie breaker.
    reverse_time = 9_999_999_999_999_999 - DateTime.to_unix(run.started_at, :microsecond)
    order = reverse_time |> Integer.to_string() |> String.pad_leading(16, "0")
    key = chat_prefix(room) <> order <> ":" <> run.id
    [{key, :not_found, run.id} | writes]
  end

  defp add_chat_index(writes, _run, _condition), do: writes

  defp chat_prefix(room), do: @chat_prefix <> room <> ":"
end
