defmodule Jidoka.Inference.Usage.StreamTracker do
  @moduledoc false

  use GenServer

  alias Jidoka.Inference.Usage

  @events [
    [:req_llm, :request, :stop],
    [:req_llm, :request, :exception]
  ]
  @stream_operations [:stream_text, :stream_object, :stream_image]

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    # The child owns the handler registration. The handler runs in ReqLLM's
    # stream process so the record is written before the stream finishes.
    Process.flag(:trap_exit, true)
    :telemetry.detach(__MODULE__)
    :ok = :telemetry.attach_many(__MODULE__, @events, &__MODULE__.handle_event/4, nil)
    {:ok, nil}
  end

  @impl true
  def terminate(_reason, _state), do: :telemetry.detach(__MODULE__)

  def observe(operation, model, opts, request, ref \\ nil) do
    id = Ecto.UUID.generate()
    started_at = System.monotonic_time()
    result = request.(tag(opts, id, operation, ref))

    case result do
      {:ok, %ReqLLM.StreamResponse{}} -> :ok
      _other -> Usage.complete_result(id, operation, model, result, started_at, ref)
    end

    result
  end

  @doc false
  def handle_event(
        [:req_llm, :request, event],
        %{duration: duration},
        %{
          mode: :stream,
          model: %LLMDB.Model{} = model,
          extra_metadata: %{jidoka_inference_usage: {id, operation}} = extra
        } = metadata,
        _config
      )
      when is_binary(id) and operation in @stream_operations do
    status = status(event, metadata)

    Usage.complete(
      id,
      operation,
      model,
      status,
      metadata[:usage],
      duration,
      extra[:jidoka_connection]
    )
  end

  def handle_event(_event, _measurements, _metadata, _config), do: :ok

  defp status(:exception, _metadata), do: :error
  defp status(:stop, %{finish_reason: :cancelled}), do: :cancelled
  defp status(:stop, _metadata), do: :ok

  defp tag(opts, id, operation, ref) do
    telemetry = Keyword.get(opts, :telemetry, Application.get_env(:req_llm, :telemetry, []))
    telemetry = if is_map(telemetry) or is_list(telemetry), do: Map.new(telemetry), else: %{}
    extra = Map.get(telemetry, :extra_metadata, Map.get(telemetry, "extra_metadata"))
    extra = if is_map(extra), do: extra, else: %{}

    extra =
      extra |> Map.delete(:jidoka_connection) |> Map.put(:jidoka_inference_usage, {id, operation})

    extra = if ref, do: Map.put(extra, :jidoka_connection, ref), else: extra

    Keyword.put(opts, :telemetry, Map.put(telemetry, :extra_metadata, extra))
  end
end
