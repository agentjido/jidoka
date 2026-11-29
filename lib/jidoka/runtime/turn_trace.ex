defmodule Jidoka.Runtime.TurnTrace do
  @moduledoc false

  require Logger

  alias Jido.AI.Context
  alias Jido.AI.Context.Snapshot
  alias Jido.AI.Reasoning.Actions.CallModel
  alias Jidoka.{Chat, Inference}

  @context_options ~w(system_prompt temperature max_tokens max_completion_tokens top_k top_p
                      frequency_penalty presence_penalty seed stop tools tool_choice output
                      output_validation reasoning_effort reasoning_tokens)a

  @tool_result [:jido, :ai, :tool, :result]
  @events [@tool_result] ++
            for(
              phase <- [:start, :stop, :exception],
              prefix <- [[:jido, :action], [:jido, :ai, :tool]],
              do: prefix ++ [phase]
            )

  def attach do
    detach()
    :telemetry.attach_many(__MODULE__, @events, &__MODULE__.observe/4, nil)
  end

  def detach, do: :telemetry.detach(__MODULE__)

  def record(turn, stage, details) do
    case Chat.record_turn_event(turn, stage, details) do
      :ok -> :ok
      {:error, :chat_storage_error} -> Logger.warning("Could not save Turn trace stage #{stage}")
    end
  end

  def observe(
        [:jido, :action, :start],
        measurements,
        %{turn_id: "reply_" <> _ = turn, action: CallModel} = metadata,
        _config
      ) do
    details = attempt_details(measurements, metadata)
    record(turn, :model_started, details)

    if Application.get_env(:jidoka, :dev_routes, false) do
      # The telemetry span and the inference call run in the same Action process.
      Inference.observe_text_requests(fn model, messages, options ->
        record_model_request(turn, details, model, messages, options)
      end)
    end

    :ok
  end

  def observe(
        [:jido, :action, phase],
        measurements,
        %{turn_id: "reply_" <> _ = turn, action: CallModel} = metadata,
        _config
      ) do
    Inference.observe_text_requests(nil)
    status = if phase == :exception, do: :error

    record(
      turn,
      :model_finished,
      Map.put(attempt_details(measurements, metadata), :status, status)
    )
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
      _error -> Logger.warning("Could not save the prepared model request for the Turn trace")
    end
  rescue
    _error -> Logger.warning("Could not save the prepared model request for the Turn trace")
  end

  defp record_model_request(_turn, _details, _model, _messages, _options), do: :ok

  defp attempt_details(measurements, metadata) do
    duration = measurements[:duration]

    %{
      attempt: metadata[:attempt],
      attempt_id: metadata[:attempt_id],
      duration_ms:
        if(is_integer(duration), do: System.convert_time_unit(duration, :native, :millisecond))
    }
  end
end
