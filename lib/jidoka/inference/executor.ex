defmodule Jidoka.Inference.Executor do
  @moduledoc false

  @default_transport Jidoka.Inference.Transport.ReqLLM

  @spec generate_text(term(), ReqLLM.Context.prompt(), keyword()) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  def generate_text(model, messages, opts \\ []) do
    observe(:generate_text, model, fn -> transport().generate_text(model, messages, opts) end)
  end

  @spec stream_text(term(), ReqLLM.Context.prompt(), keyword()) ::
          {:ok, ReqLLM.StreamResponse.t()} | {:error, term()}
  def stream_text(model, messages, opts \\ []) do
    transport().stream_text(model, messages, opts)
  end

  @spec stream_text(term(), ReqLLM.Context.prompt(), keyword(), (ReqLLM.StreamChunk.t() -> any())) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  def stream_text(model, messages, opts, on_chunk) when is_function(on_chunk, 1) do
    observe(:stream_text, model, fn ->
      with {:ok, response} <- stream_text(model, messages, opts) do
        ReqLLM.StreamResponse.process_stream(response, on_chunk: on_chunk)
      end
    end)
  end

  @spec generate_object(term(), ReqLLM.Context.prompt(), term(), keyword()) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  def generate_object(model, messages, schema, opts \\ []) do
    observe(:generate_object, model, fn ->
      transport().generate_object(model, messages, schema, opts)
    end)
  end

  def generate_image(model, prompt_or_messages, opts \\ []) do
    observe(:generate_image, model, fn ->
      transport().generate_image(model, prompt_or_messages, opts)
    end)
  end

  def stream_image(model, prompt_or_messages, opts \\ []) do
    observe(:stream_image, model, fn ->
      transport().stream_image(model, prompt_or_messages, opts)
    end)
  end

  def generate_video(model, content, opts \\ []) do
    observe(:generate_video, model, fn -> transport().generate_video(model, content, opts) end)
  end

  def query_video(model, task_id, opts \\ []) do
    observe(:query_video, model, fn -> transport().query_video(model, task_id, opts) end)
  end

  def wait_video(model, task_id, opts \\ []) do
    observe(:wait_video, model, fn -> transport().wait_video(model, task_id, opts) end)
  end

  def retrieve_video_file(model, file_id, opts \\ []) do
    observe(:retrieve_video_file, model, fn ->
      transport().retrieve_video_file(model, file_id, opts)
    end)
  end

  def upload_video_file(model, file_binary, opts \\ []) do
    observe(:upload_video_file, model, fn ->
      transport().upload_video_file(model, file_binary, opts)
    end)
  end

  def stream_object(model, messages, schema, opts \\ []) do
    transport().stream_object(model, messages, schema, opts)
  end

  @spec embed(term(), String.t() | [String.t()], keyword()) :: {:ok, term()} | {:error, term()}
  def embed(model, input, opts \\ []) do
    observe(:embed, model, fn -> transport().embed(model, input, opts) end)
  end

  def rerank(model, opts \\ []) do
    observe(:rerank, model, fn -> transport().rerank(model, opts) end)
  end

  def compact_context(model, messages, opts \\ []) do
    observe(:compact_context, model, fn -> transport().compact_context(model, messages, opts) end)
  end

  @spec evaluate(term(), term(), map(), keyword()) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  def evaluate(model, state, questions, opts \\ []) do
    observe(:evaluate, model, fn -> transport().evaluate(model, state, questions, opts) end)
  end

  def evaluation_models, do: transport().evaluation_models()

  def ocr(model, document_binary, opts \\ []) do
    observe(:ocr, model, fn -> transport().ocr(model, document_binary, opts) end)
  end

  def ocr_file(model, path, opts \\ []) do
    observe(:ocr_file, model, fn -> transport().ocr_file(model, path, opts) end)
  end

  def transcribe(model, audio, opts \\ []) do
    observe(:transcribe, model, fn -> transport().transcribe(model, audio, opts) end)
  end

  def transcribe_detailed(model, audio, opts \\ []) do
    observe(:transcribe_detailed, model, fn ->
      transport().transcribe_detailed(model, audio, opts)
    end)
  end

  def speak(model, text, opts \\ []) do
    observe(:speak, model, fn -> transport().speak(model, text, opts) end)
  end

  def speak_detailed(model, text, opts \\ []) do
    observe(:speak_detailed, model, fn -> transport().speak_detailed(model, text, opts) end)
  end

  defp observe(operation, model, request) do
    started_at = System.monotonic_time()
    result = request.()

    :telemetry.execute(
      [:jidoka, :inference, :request, :stop],
      measurements(result, started_at),
      metadata(operation, model, result)
    )

    result
  end

  defp measurements(result, started_at) do
    result
    |> usage()
    |> Map.put(:duration, System.monotonic_time() - started_at)
  end

  defp usage({:ok, %ReqLLM.Response{} = response}), do: usage(response.usage)
  defp usage({:ok, %{usage: usage}}), do: usage(usage)

  defp usage(usage) when is_map(usage) do
    usage
    |> ReqLLM.Usage.normalize()
    |> Map.take([
      :input_tokens,
      :output_tokens,
      :total_tokens,
      :cache_read_tokens,
      :cache_write_tokens,
      :reasoning_tokens,
      :total_cost
    ])
  end

  defp usage(_result), do: %{}

  defp metadata(operation, model, result) do
    {model, provider} = model_metadata(model)

    %{
      operation: operation,
      model: model,
      provider: provider,
      status: if(match?({:ok, _value}, result), do: :ok, else: :error)
    }
  end

  defp model_metadata(model) when is_binary(model) do
    case LLMDB.parse(model) do
      {:ok, {provider, _model_id} = reference} -> {LLMDB.format(reference), provider}
      {:error, _reason} -> {model, nil}
    end
  end

  defp model_metadata({provider, model_id}) when is_atom(provider) and is_binary(model_id),
    do: {LLMDB.format({provider, model_id}), provider}

  defp model_metadata(%LLMDB.Model{provider: provider, id: model_id}),
    do: {LLMDB.format({provider, model_id}), provider}

  defp model_metadata(_model), do: {nil, nil}

  defp transport do
    :jidoka
    |> Application.get_env(Jidoka.Inference, [])
    |> Keyword.get(:transport, @default_transport)
  end
end
