defmodule Jidoka.Runtime.RepairHandoff do
  @moduledoc false
  @behaviour Jido.AI.ToolSource

  alias Jido.{Agent, AgentServer, Id, Session, Signal}
  alias Jido.AgentServer.{Pending, TurnResult}
  alias Jido.Persistence.Config
  alias Jidoka.{Agents, Chat, Storage}
  alias Jidoka.Runtime.{RepairAgent, SessionTurn, TestRuns}

  @handoff "repair_with_history"
  @read "read_repair_evidence"
  @timeout 20_000
  @prompt_limit 6_000
  @reference_keys ~w(session_id sequence turn_id)

  @impl true
  def list_tools(%{refs: _refs} = scope, context) do
    tools =
      if child?(scope, context) do
        [%{name: @read, description: "Read the selected history entries for this repair."}]
      else
        []
      end

    {:ok, tools}
  end

  def list_tools(scope, context) do
    tools =
      if parent?(scope, context) do
        [
          %{
            name: @handoff,
            description:
              "Ask a fresh Agent to draft a prompt repair that needs exact past evidence. " <>
                "Select up to three entries with chat.turns.search first. " <>
                "Use once per Operator Turn. Returns a suggestion for owner review.",
            parameter_schema: %{
              "type" => "object",
              "properties" => %{
                "failed_run_id" => %{"type" => "string"},
                "expected_stream_version" => %{"type" => "integer", "minimum" => 1},
                "summary" => %{
                  "type" => "string",
                  "description" => "State the repair objective and what prior evidence is needed."
                },
                "entries" => %{
                  "type" => "array",
                  "minItems" => 1,
                  "maxItems" => 3,
                  "items" => %{
                    "type" => "object",
                    "properties" => %{
                      "session_id" => %{"type" => "string"},
                      "sequence" => %{"type" => "integer", "minimum" => 0},
                      "turn_id" => %{"type" => "string"}
                    },
                    "required" => @reference_keys,
                    "additionalProperties" => false
                  }
                }
              },
              "required" => ~w(failed_run_id expected_stream_version summary entries),
              "additionalProperties" => false
            }
          }
        ]
      else
        []
      end

    {:ok, tools}
  end

  @impl true
  def run_tool(%{name: @handoff, arguments: args}, scope, context) do
    if parent?(scope, context), do: handoff(scope, args), else: {:error, :forbidden}
  end

  def run_tool(%{name: @read, arguments: args}, scope, context) when args == %{} do
    if child?(scope, context), do: read_evidence(scope), else: {:error, :forbidden}
  end

  def run_tool(_call, _scope, _context), do: {:error, :forbidden}

  defp parent?(%{parent_turn: turn}, %{agent_id: "operator", turn_id: turn}), do: true
  defp parent?(_scope, _context), do: false

  defp child?(
         %{child_turn: turn, child_agent: agent, expires_at: expiry},
         %{turn_id: turn, agent_id: agent}
       ),
       do: System.monotonic_time(:millisecond) < expiry

  defp child?(_scope, _context), do: false

  defp handoff(
         %{owner_id: owner, room_id: room, parent_turn: parent_turn} = scope,
         %{
           "failed_run_id" => run_id,
           "expected_stream_version" => version,
           "summary" => summary,
           "entries" => refs
         }
       ) do
    with true <- text?(run_id, 255) and text?(summary, 1_000),
         true <- valid_refs?(refs) and Enum.all?(refs, &(&1["turn_id"] != parent_turn)),
         :ok <- private_room(scope),
         {:ok, %{status: :failed, stage: stage, agent_id: id} = run}
         when stage in [:expectation, :response] <-
           TestRuns.get_chat_test(owner, room, run_id),
         {:ok, %{stream_version: ^version, fields: %{"prompt" => prompt}}} <- Agents.editor(id),
         true <- text?(prompt, @prompt_limit),
         {:ok, %{saved: %{model: model}}} when is_binary(model) <- Agents.operator_version(),
         :ok <- reserve(parent_turn) do
      turn = Id.uuid7()

      child_scope = %{
        owner_id: owner,
        room_id: room,
        refs: refs,
        child_turn: turn,
        child_agent: "repair-" <> turn,
        expires_at: System.monotonic_time(:millisecond) + @timeout
      }

      brief = %{
        summary: summary,
        failed_run: Map.take(run, [:id, :revision, :input, :expectation, :output, :stage]),
        base_stream_version: version,
        prompt: prompt
      }

      with {:ok, candidate} <- invoke(child_scope, model, brief),
           {:ok, %{stream_version: ^version}} <- Agents.editor(id),
           :ok <- private_room(scope) do
        {:ok,
         Map.merge(candidate, %{
           "agent_id" => id,
           "expected_stream_version" => version,
           "failed_run_id" => run_id
         })}
      else
        {:ok, _changed} -> {:error, :agent_stream_conflict}
        {:error, _reason} = error -> error
      end
    else
      {:ok, %{stream_version: _changed}} -> {:error, :agent_stream_conflict}
      {:error, _reason} = error -> error
      _invalid -> {:error, :invalid_repair_request}
    end
  end

  defp handoff(_scope, _args), do: {:error, :invalid_repair_request}

  defp valid_refs?(refs) when is_list(refs) and length(refs) in 1..3 do
    Enum.uniq(refs) == refs and
      Enum.all?(refs, fn
        %{"session_id" => session, "sequence" => sequence, "turn_id" => turn} = ref
        when map_size(ref) == 3 and is_integer(sequence) and sequence in 0..2_147_483_647 ->
          text?(session, 255) and text?(turn, 255)

        _other ->
          false
      end)
  end

  defp valid_refs?(_refs), do: false

  defp private_room(%{owner_id: owner, room_id: room}) do
    case Chat.get_room({:human, owner}, room) do
      {:ok,
       %{
         kind: :dm,
         owner: {:human, ^owner},
         direct_agent_id: "operator",
         agents: [%{agent_id: "operator"}]
       }} ->
        :ok

      _unavailable ->
        {:error, :forbidden}
    end
  end

  defp reserve(turn) do
    with {:ok, config} <- Config.open(Storage.checkpoint_adapter()),
         :ok <-
           Storage.compare_and_swap_checkpoints(config.store, [
             {"jidoka:repair-handoff:" <> turn, :not_found, "started"}
           ]) do
      :ok
    else
      {:error, :conflict} -> {:error, :repair_already_attempted}
      {:error, _reason} -> {:error, :repair_unavailable}
    end
  end

  defp read_evidence(%{refs: refs} = scope) do
    with :ok <- private_room(scope) do
      collect_evidence(scope.room_id, refs)
    end
  end

  defp collect_evidence(room, refs) do
    Enum.reduce_while(refs, {:ok, []}, fn ref, {:ok, entries} ->
      case read_entry(room, ref) do
        {:ok, entry} -> {:cont, {:ok, [entry | entries]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, entries} -> {:ok, %{entries: Enum.reverse(entries)}}
      error -> error
    end
  end

  defp read_entry(room, %{"session_id" => session, "sequence" => sequence, "turn_id" => turn}) do
    query = %{"session_id" => session, "from_sequence" => sequence, "limit" => 1}

    case Chat.read_turn_history({:agent, "operator"}, room, query) do
      {:ok, %{entries: [%{session_id: ^session, sequence: ^sequence, turn_id: ^turn} = entry]}} ->
        {:ok, Map.take(entry, [:turn_id, :kind, :name, :text, :next_text_offset])}

      _unavailable ->
        {:error, :evidence_unavailable}
    end
  end

  defp invoke(scope, model, brief) do
    with {:ok, agent} <- Agent.instantiate(RepairAgent, id: scope.child_agent),
         {:ok, worker} <-
           Jido.start_agent(Jidoka.Jido, agent,
             persistence: false,
             idle_timeout: @timeout,
             idle_policy: :stop
           ) do
      try do
        run_turn(worker, scope, model, brief)
      after
        AgentServer.cancel_turn(worker, scope.child_turn)
        Jido.stop_agent(Jidoka.Jido, worker)
      end
    else
      {:error, _reason} -> {:error, :repair_unavailable}
    end
  catch
    :exit, _reason -> {:error, :repair_unavailable}
  end

  defp run_turn(worker, scope, model, brief) do
    session = Session.new()
    input = [%{"type" => "text", "text" => Jason.encode!(brief)}]

    signal =
      Signal.new!(
        "jido.ai.request",
        %{input: input, model: model, stream: false, tool_policy: %{requirement: :required}},
        source: "/jidoka/repair",
        id: scope.child_turn
      )

    context =
      session
      |> SessionTurn.context(signal, :none)
      |> Map.merge(%{
        jido_ai_tool_sources: [{__MODULE__, scope}],
        jido_ai_inference_client:
          Application.get_env(:jidoka, :inference_client, Jidoka.Inference.Client)
      })

    with :ok <- AgentServer.await_ready(worker),
         %Pending{} = pending <-
           AgentServer.submit(worker, signal, turn_id: signal.id, context: context),
         {:ok,
          %TurnResult{status: :committed, reply: %Signal{type: "jido.ai.response", data: data}}} <-
           AgentServer.await(pending, @timeout) do
      candidate(data, scope.refs)
    else
      _unavailable -> {:error, :repair_unavailable}
    end
  end

  defp candidate(
         %{
           status: :completed,
           output: output,
           tool_attempts: [%{tool_name: @read, status: :ok}]
         },
         refs
       )
       when is_binary(output) do
    json =
      output
      |> String.trim()
      |> String.replace_prefix("```json", "")
      |> String.replace_suffix("```", "")

    with {:ok,
          %{
            "prompt" => prompt,
            "reason" => reason,
            "regression_check" => check,
            "source_turn_ids" => sources
          } = result}
         when map_size(result) == 4 and is_list(sources) and sources != [] <- Jason.decode(json),
         true <- text?(prompt, @prompt_limit) and text?(reason, 1_000) and text?(check, 1_000),
         true <-
           Enum.uniq(sources) == sources and sources -- Enum.map(refs, & &1["turn_id"]) == [] do
      {:ok, result}
    else
      {:ok, %{"status" => "evidence_unavailable"}} -> {:error, :evidence_unavailable}
      _invalid -> {:error, :invalid_repair_candidate}
    end
  end

  defp candidate(%{tool_attempts: [%{tool_name: @read, status: :error}]}, _refs),
    do: {:error, :evidence_unavailable}

  defp candidate(_data, _refs), do: {:error, :repair_unavailable}

  defp text?(value, max) do
    is_binary(value) and byte_size(value) in 1..max and String.valid?(value) and
      not String.contains?(value, <<0>>) and String.trim(value) != ""
  end
end
