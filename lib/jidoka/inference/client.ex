defmodule Jidoka.Inference.Client do
  @moduledoc "Runs Jido inference requests through ReqLLM and records usage."

  alias Jidoka.Inference
  alias Jidoka.Inference.{Connection, Credentials, Harness, Usage}
  alias Jidoka.Inference.Usage.StreamTracker
  alias ReqLLM.{Context, Message}
  alias ReqLLM.Message.ReasoningDetails

  @behaviour Jido.AI.InferenceClient

  @impl true
  def generate_text(model, messages, opts, ref) do
    with {:ok, authorized} <- Connection.options(ref, model, opts) do
      messages = restore_reasoning_details(messages)
      Inference.notify_text_request(model, messages, opts)

      Usage.observe(
        :generate_text,
        model,
        fn ->
          ReqLLM.generate_text(model, messages, authorized)
        end,
        ref
      )
    end
  end

  @impl true
  def stream_text(model, messages, opts, ref) do
    with {:ok, authorized} <- Connection.options(ref, model, opts) do
      messages = restore_reasoning_details(messages)
      Inference.notify_text_request(model, messages, opts)

      StreamTracker.observe(
        :stream_text,
        model,
        authorized,
        fn tagged ->
          ReqLLM.stream_text(model, messages, tagged)
        end,
        ref
      )
    end
  end

  @spec generate_text(term(), ReqLLM.Context.prompt(), keyword()) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  @impl true
  def generate_text(model, messages, opts) do
    messages = restore_reasoning_details(messages)
    Inference.notify_text_request(model, messages, opts)
    opts = Credentials.request_options(model, opts)

    Usage.observe(:generate_text, model, fn ->
      if Harness.model?(model),
        do: Harness.generate_text(model, messages, opts),
        else: ReqLLM.generate_text(model, messages, opts)
    end)
  end

  @spec stream_text(term(), ReqLLM.Context.prompt(), keyword()) ::
          {:ok, ReqLLM.StreamResponse.t()} | {:error, term()}
  @impl true
  def stream_text(model, messages, opts) do
    messages = restore_reasoning_details(messages)
    Inference.notify_text_request(model, messages, opts)
    opts = Credentials.request_options(model, opts)

    if Harness.model?(model) do
      Usage.observe(:stream_text, model, fn -> Harness.stream_text(model, messages, opts) end)
    else
      StreamTracker.observe(:stream_text, model, opts, fn opts ->
        ReqLLM.stream_text(model, messages, opts)
      end)
    end
  end

  @spec generate_object(term(), ReqLLM.Context.prompt(), term(), keyword()) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  @impl true
  def generate_object(model, messages, schema, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:generate_object, model, fn ->
      ReqLLM.generate_object(model, messages, schema, opts)
    end)
  end

  @impl true
  def generate_image(model, prompt_or_messages, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:generate_image, model, fn ->
      ReqLLM.generate_image(model, prompt_or_messages, opts)
    end)
  end

  @impl true
  def stream_image(model, prompt_or_messages, opts) do
    opts = Credentials.request_options(model, opts)

    StreamTracker.observe(:stream_image, model, opts, fn opts ->
      ReqLLM.stream_image(model, prompt_or_messages, opts)
    end)
  end

  @impl true
  def generate_video(model, content, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:generate_video, model, fn ->
      ReqLLM.generate_video(model, content, opts)
    end)
  end

  @impl true
  def query_video(model, task_id, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:query_video, model, fn -> ReqLLM.query_video(model, task_id, opts) end)
  end

  @impl true
  def wait_video(model, task_id, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:wait_video, model, fn -> ReqLLM.wait_video(model, task_id, opts) end)
  end

  @impl true
  def retrieve_video_file(model, file_id, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:retrieve_video_file, model, fn ->
      ReqLLM.retrieve_video_file(model, file_id, opts)
    end)
  end

  @impl true
  def upload_video_file(model, file_binary, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:upload_video_file, model, fn ->
      ReqLLM.upload_video_file(model, file_binary, opts)
    end)
  end

  @impl true
  def stream_object(model, messages, schema, opts) do
    opts = Credentials.request_options(model, opts)

    StreamTracker.observe(:stream_object, model, opts, fn opts ->
      ReqLLM.stream_object(model, messages, schema, opts)
    end)
  end

  @spec embed(term(), String.t() | [String.t()], keyword()) :: {:ok, term()} | {:error, term()}
  @impl true
  def embed(model, input, opts) do
    opts = Credentials.request_options(model, opts)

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
    opts = Credentials.request_options(model, opts)

    Usage.observe(:rerank, model, fn -> ReqLLM.rerank(model, opts) end)
  end

  @impl true
  def compact_context(model, messages, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:compact_context, model, fn ->
      ReqLLM.compact_context(model, messages, opts)
    end)
  end

  @spec evaluate(term(), term(), map(), keyword()) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  @impl true
  def evaluate(model, state, questions, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:evaluate, model, fn -> ReqLLM.evaluate(model, state, questions, opts) end)
  end

  @impl true
  def evaluation_models, do: ReqLLM.evaluation_models()

  @impl true
  def ocr(model, document_binary, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:ocr, model, fn -> ReqLLM.ocr(model, document_binary, opts) end)
  end

  @impl true
  def ocr_file(model, path, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:ocr_file, model, fn -> ReqLLM.ocr_file(model, path, opts) end)
  end

  @impl true
  def transcribe(model, audio, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:transcribe, model, fn -> ReqLLM.transcribe(model, audio, opts) end)
  end

  @impl true
  def transcribe_detailed(model, audio, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:transcribe_detailed, model, fn ->
      ReqLLM.transcribe_detailed(model, audio, opts)
    end)
  end

  @impl true
  def speak(model, text, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:speak, model, fn -> ReqLLM.speak(model, text, opts) end)
  end

  @impl true
  def speak_detailed(model, text, opts) do
    opts = Credentials.request_options(model, opts)

    Usage.observe(:speak_detailed, model, fn -> ReqLLM.speak_detailed(model, text, opts) end)
  end

  # Jido stores reasoning details as portable maps. ReqLLM request encoders
  # use the typed details to replay reasoning with the following tool output.
  defp restore_reasoning_details(%Context{} = context) do
    messages =
      Enum.map(context.messages, fn
        %Message{reasoning_details: [_ | _] = details} = message ->
          %{message | reasoning_details: Enum.map(details, &restore_reasoning_detail/1)}

        message ->
          message
      end)

    %{context | messages: messages}
  end

  defp restore_reasoning_details(prompt), do: prompt

  defp restore_reasoning_detail(%{"index" => index} = detail) when is_integer(index) do
    provider =
      Enum.find(ReqLLM.Providers.list(), &(Atom.to_string(&1) == detail["provider"]))

    %ReasoningDetails{
      index: index,
      text: detail["text"],
      signature: detail["signature"],
      encrypted?: detail["encrypted?"] == true,
      format: detail["format"],
      provider: provider,
      provider_data: detail["provider_data"] || %{}
    }
  end

  defp restore_reasoning_detail(detail), do: detail
end
