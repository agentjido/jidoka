defmodule Jidoka.Inference.Client do
  @moduledoc "Runs Jido inference requests through ReqLLM and records usage."

  alias Jidoka.Inference.Usage
  alias Jidoka.Inference.Usage.StreamTracker

  @behaviour Jido.AI.InferenceClient

  @spec generate_text(term(), ReqLLM.Context.prompt(), keyword()) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  @impl true
  def generate_text(model, messages, opts) do
    Usage.observe(:generate_text, model, fn ->
      ReqLLM.generate_text(model, messages, opts)
    end)
  end

  @spec stream_text(term(), ReqLLM.Context.prompt(), keyword()) ::
          {:ok, ReqLLM.StreamResponse.t()} | {:error, term()}
  @impl true
  def stream_text(model, messages, opts) do
    StreamTracker.observe(:stream_text, model, opts, fn opts ->
      ReqLLM.stream_text(model, messages, opts)
    end)
  end

  @spec generate_object(term(), ReqLLM.Context.prompt(), term(), keyword()) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  @impl true
  def generate_object(model, messages, schema, opts) do
    Usage.observe(:generate_object, model, fn ->
      ReqLLM.generate_object(model, messages, schema, opts)
    end)
  end

  @impl true
  def generate_image(model, prompt_or_messages, opts) do
    Usage.observe(:generate_image, model, fn ->
      ReqLLM.generate_image(model, prompt_or_messages, opts)
    end)
  end

  @impl true
  def stream_image(model, prompt_or_messages, opts) do
    StreamTracker.observe(:stream_image, model, opts, fn opts ->
      ReqLLM.stream_image(model, prompt_or_messages, opts)
    end)
  end

  @impl true
  def generate_video(model, content, opts) do
    Usage.observe(:generate_video, model, fn ->
      ReqLLM.generate_video(model, content, opts)
    end)
  end

  @impl true
  def query_video(model, task_id, opts) do
    Usage.observe(:query_video, model, fn -> ReqLLM.query_video(model, task_id, opts) end)
  end

  @impl true
  def wait_video(model, task_id, opts) do
    Usage.observe(:wait_video, model, fn -> ReqLLM.wait_video(model, task_id, opts) end)
  end

  @impl true
  def retrieve_video_file(model, file_id, opts) do
    Usage.observe(:retrieve_video_file, model, fn ->
      ReqLLM.retrieve_video_file(model, file_id, opts)
    end)
  end

  @impl true
  def upload_video_file(model, file_binary, opts) do
    Usage.observe(:upload_video_file, model, fn ->
      ReqLLM.upload_video_file(model, file_binary, opts)
    end)
  end

  @impl true
  def stream_object(model, messages, schema, opts) do
    StreamTracker.observe(:stream_object, model, opts, fn opts ->
      ReqLLM.stream_object(model, messages, schema, opts)
    end)
  end

  @spec embed(term(), String.t() | [String.t()], keyword()) :: {:ok, term()} | {:error, term()}
  @impl true
  def embed(model, input, opts) do
    {effective_opts, _warnings} =
      ReqLLM.ModelInput.merge_tuple_defaults_with_warnings(model, :embedding, opts)

    result =
      Usage.observe(:embed, model, fn ->
        ReqLLM.embed(model, input, Keyword.put(opts, :return_usage, true))
      end)

    case result do
      {:ok, %{embedding: vectors, usage: _usage}} ->
        if Keyword.get(effective_opts, :return_usage, false), do: result, else: {:ok, vectors}

      _other ->
        result
    end
  end

  @impl true
  def rerank(model, opts) do
    Usage.observe(:rerank, model, fn -> ReqLLM.rerank(model, opts) end)
  end

  @impl true
  def compact_context(model, messages, opts) do
    Usage.observe(:compact_context, model, fn ->
      ReqLLM.compact_context(model, messages, opts)
    end)
  end

  @spec evaluate(term(), term(), map(), keyword()) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  @impl true
  def evaluate(model, state, questions, opts) do
    Usage.observe(:evaluate, model, fn -> ReqLLM.evaluate(model, state, questions, opts) end)
  end

  @impl true
  def evaluation_models, do: ReqLLM.evaluation_models()

  @impl true
  def ocr(model, document_binary, opts) do
    Usage.observe(:ocr, model, fn -> ReqLLM.ocr(model, document_binary, opts) end)
  end

  @impl true
  def ocr_file(model, path, opts) do
    Usage.observe(:ocr_file, model, fn -> ReqLLM.ocr_file(model, path, opts) end)
  end

  @impl true
  def transcribe(model, audio, opts) do
    Usage.observe(:transcribe, model, fn -> ReqLLM.transcribe(model, audio, opts) end)
  end

  @impl true
  def transcribe_detailed(model, audio, opts) do
    Usage.observe(:transcribe_detailed, model, fn ->
      ReqLLM.transcribe_detailed(model, audio, opts)
    end)
  end

  @impl true
  def speak(model, text, opts) do
    Usage.observe(:speak, model, fn -> ReqLLM.speak(model, text, opts) end)
  end

  @impl true
  def speak_detailed(model, text, opts) do
    Usage.observe(:speak_detailed, model, fn -> ReqLLM.speak_detailed(model, text, opts) end)
  end
end
