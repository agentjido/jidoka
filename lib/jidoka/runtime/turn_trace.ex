defmodule Jidoka.Runtime.TurnTrace do
  @moduledoc false

  require Logger

  alias Jido.AI.Context
  alias Jido.AI.Context.Snapshot
  alias Jido.AI.Reasoning.Actions.CallModel
  alias Jido.Telemetry.AI, as: AITelemetry
  alias Jidoka.{Chat, Inference}

  @context_options ~w(system_prompt temperature max_tokens max_completion_tokens top_k top_p
                      frequency_penalty presence_penalty seed stop tools tool_choice output
                      output_validation reasoning_effort reasoning_tokens)a

  @tool_result [:jido, :ai, :tool, :result]
  @link_write [:jidoka, :link, :write, :result]
  @events [@tool_result, @link_write] ++
            for(
              {prefix, phases} <- [
                {[:jido, :ai, :model], [:start, :context_ready, :stop, :exception]},
                {[:req_llm, :request], [:start, :stop, :exception]}
              ],
              phase <- phases,
              do: prefix ++ [phase]
            ) ++
            for(
              phase <- [:start, :stop, :exception],
              prefix <- [[:jido, :action], [:jido, :ai, :tool]],
              do: prefix ++ [phase]
            )

  @doc "Attaches the telemetry handler for Turn traces."
  def attach do
    detach()
    :telemetry.attach_many(__MODULE__, @events, &__MODULE__.observe/4, nil)
  end

  @doc "Detaches the Turn trace telemetry handler."
  def detach, do: :telemetry.detach(__MODULE__)

  @doc "Saves a stage of a Chat Turn trace."
  def record(turn, stage, details, at \\ nil) do
    case Chat.record_turn_event(turn, stage, details, nil, at) do
      :ok -> :ok
      {:error, :chat_storage_error} -> Logger.warning("Could not save Turn trace stage #{stage}")
    end
  end

  @doc "Converts matching telemetry events into Chat Turn trace records."
  def observe(
        [:jido, :ai, :model, phase],
        measurements,
        %{turn_id: "reply_" <> _ = turn, model_attempt_id: id} = metadata,
        _config
      ) do
    details = %{
      name: metadata[:model],
      model_attempt_id: id,
      attempt: metadata[:attempt],
      status: if(phase == :exception, do: :error, else: metadata[:status]),
      duration_ms: milliseconds(measurements[:duration])
    }

    stage =
      case phase do
        :start -> :model_started
        :context_ready -> :model_context_ready
        _ending -> :model_finished
      end

    record(turn, stage, details, milliseconds(measurements[:system_time]))

    case phase do
      :start -> observe_model_request(turn, %{model_attempt_id: id})
      :context_ready -> :ok
      _ending -> Inference.observe_text_requests(nil)
    end
  end

  def observe(
        [:req_llm, :request, phase],
        measurements,
        %{
          extra_metadata: %{
            jido_model_attempt: %{turn_id: "reply_" <> _ = turn, model_attempt_id: id}
          }
        } = metadata,
        _config
      ) do
    stage = if phase == :start, do: :model_provider_started, else: :model_provider_finished

    record(
      turn,
      stage,
      %{
        model_attempt_id: id,
        request_id: metadata[:request_id],
        status: if(phase == :exception, do: :error),
        duration_ms: milliseconds(measurements[:duration]),
        time_to_first_chunk_ms: milliseconds(get_in(metadata, [:streaming, :time_to_first_chunk]))
      },
      milliseconds(measurements[:system_time])
    )
  end

  def observe(
        [:jido, :action, :start],
        measurements,
        %{turn_id: "reply_" <> _ = turn, action: CallModel} = metadata,
        _config
      ) do
    unless function_exported?(AITelemetry, :model_events, 0) do
      details = attempt_details(measurements, metadata)
      record(turn, :model_started, details)
      observe_model_request(turn, details)
    end

    :ok
  end

  def observe(
        [:jido, :action, phase],
        measurements,
        %{turn_id: "reply_" <> _ = turn, action: CallModel} = metadata,
        _config
      ) do
    unless function_exported?(AITelemetry, :model_events, 0) do
      Inference.observe_text_requests(nil)
      status = if phase == :exception, do: :error

      record(
        turn,
        :model_finished,
        Map.put(attempt_details(measurements, metadata), :status, status)
      )
    end
  end

  def observe(@link_write, _measurements, %{turn_id: "reply_" <> _ = turn} = metadata, _config) do
    record(turn, :link_write, metadata)
  end

  def observe(
        @tool_result,
        measurements,
        %{turn_id: "reply_" <> _ = turn} = metadata,
        _config
      ) do
    record(turn, :action_result, %{
      name: metadata[:tool_name],
      status: metadata[:status],
      call_id: metadata[:tool_call_id],
      round: metadata[:tool_round],
      duration_ms: measurements[:duration_ms],
      effects: measurements[:effects_count]
    })
  end

  def observe(
        [:jido, :ai, :tool, phase],
        measurements,
        %{turn_id: "reply_" <> _ = turn} = metadata,
        _config
      ) do
    stage = if phase == :start, do: :action_started, else: :action_finished

    record(
      turn,
      stage,
      Map.merge(attempt_details(measurements, metadata), %{
        name: metadata[:tool_name],
        status: metadata[:status],
        call_id: metadata[:tool_call_id]
      })
    )
  end

  def observe(_event, _measurements, _metadata, _config), do: :ok

  defp observe_model_request(turn, details) do
    if Application.get_env(:jidoka, :dev_routes, false) do
      Inference.observe_text_requests(fn model, messages, options ->
        started = System.monotonic_time()
        result = record_model_request(turn, details, model, messages, options)

        finish_model_snapshot(turn, details, result, started)
      end)
    end
  end

  defp finish_model_snapshot(turn, details, result, started) do
    if details[:model_attempt_id] do
      record(
        turn,
        :model_snapshot_finished,
        Map.merge(details, %{
          duration_ms: milliseconds(System.monotonic_time() - started),
          status: result
        })
      )
    end
  end

  defp record_model_request(turn, details, model, %ReqLLM.Context{} = messages, options) do
    with {:ok, %{provider: provider, id: id}} <- ReqLLM.model(model),
         name = "#{provider}:#{id}",
         {:ok, context} <- Context.new(messages),
         {:ok, ready} <-
           Context.prepare(context, model: name, options: Keyword.take(options, @context_options)),
         snapshot = Snapshot.new(ready, content: :full),
         {:ok, json} <- Jason.encode(snapshot.request),
         :ok <- Chat.record_turn_event(turn, :model_request, Map.put(details, :name, name), json) do
      :ok
    else
      _error -> snapshot_error()
    end
  rescue
    _error -> snapshot_error()
  end

  defp record_model_request(_turn, _details, _model, _messages, _options), do: :ok

  defp snapshot_error do
    Logger.warning("Could not save the prepared model request for the Turn trace")
    :error
  end

  defp attempt_details(measurements, metadata) do
    %{
      attempt: metadata[:attempt],
      attempt_id: metadata[:attempt_id],
      duration_ms: milliseconds(measurements[:duration])
    }
  end

  defp milliseconds(value) when is_integer(value),
    do: System.convert_time_unit(value, :native, :millisecond)

  defp milliseconds(_value), do: nil
end
