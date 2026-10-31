defmodule Jidoka.Inference.ExecutorTest do
  use ExUnit.Case, async: false

  alias Jidoka.Inference

  defmodule Transport do
    @behaviour Jidoka.Inference.Transport

    @impl true
    def generate_text(model, messages, _opts), do: {:ok, response(model, messages)}

    @impl true
    def stream_text(_model, _messages, _opts), do: {:error, :not_implemented}

    @impl true
    def generate_object(model, messages, _schema, _opts), do: {:ok, response(model, messages)}

    @impl true
    def generate_image(_model, _prompt_or_messages, _opts), do: {:error, :not_implemented}

    @impl true
    def stream_image(_model, _prompt_or_messages, _opts), do: {:error, :not_implemented}

    @impl true
    def generate_video(_model, _content, _opts), do: {:error, :not_implemented}

    @impl true
    def query_video(_model, _task_id, _opts), do: {:error, :not_implemented}

    @impl true
    def wait_video(_model, _task_id, _opts), do: {:error, :not_implemented}

    @impl true
    def retrieve_video_file(_model, _file_id, _opts), do: {:error, :not_implemented}

    @impl true
    def upload_video_file(_model, _file_binary, _opts), do: {:error, :not_implemented}

    @impl true
    def stream_object(_model, _messages, _schema, _opts), do: {:error, :not_implemented}

    @impl true
    def embed(_model, _input, _opts) do
      {:ok, %{embedding: [0.1], usage: %{input_tokens: 2, output_tokens: 0}}}
    end

    @impl true
    def rerank(_model, _opts), do: {:error, :not_implemented}

    @impl true
    def compact_context(_model, _messages, _opts), do: {:error, :not_implemented}

    @impl true
    def evaluate(model, _state, _questions, _opts), do: {:ok, response(model, nil)}

    @impl true
    def evaluation_models, do: []

    @impl true
    def ocr(_model, _document_binary, _opts), do: {:error, :not_implemented}

    @impl true
    def ocr_file(_model, _path, _opts), do: {:error, :not_implemented}

    @impl true
    def transcribe(_model, _audio, _opts), do: {:error, :not_implemented}

    @impl true
    def transcribe_detailed(_model, _audio, _opts), do: {:error, :not_implemented}

    @impl true
    def speak(_model, _text, _opts), do: {:error, :not_implemented}

    @impl true
    def speak_detailed(_model, _text, _opts), do: {:error, :not_implemented}

    defp response(model, context) do
      %ReqLLM.Response{
        id: "response-1",
        model: model,
        context: context,
        finish_reason: :stop,
        message: ReqLLM.Context.assistant("done"),
        usage: %{input_tokens: 3, output_tokens: 2}
      }
    end
  end

  setup do
    original = Application.get_env(:jidoka, Inference, [])
    Application.put_env(:jidoka, Inference, Keyword.put(original, :transport, Transport))

    handler_id = "inference-executor-#{System.unique_integer([:positive])}"
    test_pid = self()

    :telemetry.attach(
      handler_id,
      [:jidoka, :inference, :request, :stop],
      fn event, measurements, metadata, _config ->
        send(test_pid, {:inference_event, event, measurements, metadata})
      end,
      nil
    )

    on_exit(fn ->
      :telemetry.detach(handler_id)
      Application.put_env(:jidoka, Inference, original)
    end)

    :ok
  end

  test "evaluation uses the inference transport and reports usage" do
    assert {:ok, %ReqLLM.Response{}} =
             Inference.evaluate(
               "openai:gpt-5-mini",
               %{ticket: "refund"},
               %{urgent: %{type: :boolean, instructions: "Is this urgent?"}}
             )

    assert_receive {:inference_event, [:jidoka, :inference, :request, :stop], measurements,
                    metadata}

    assert measurements.input_tokens == 3
    assert measurements.output_tokens == 2
    assert measurements.total_tokens == 5
    assert is_integer(measurements.duration)
    assert metadata.operation == :evaluate
    assert metadata.model == "openai:gpt-5-mini"
    assert metadata.provider == :openai
    assert metadata.status == :ok
  end

  test "embedding usage uses the same completion event" do
    assert {:ok, %{embedding: [0.1]}} =
             Inference.embed("openai:text-embedding-3-small", "hello")

    assert_receive {:inference_event, _event, measurements, metadata}
    assert measurements.input_tokens == 2
    assert measurements.total_tokens == 2
    assert metadata.operation == :embed
  end
end
