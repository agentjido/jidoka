defmodule Jidoka.Inference.ClientTest do
  use Jidoka.StorageCase, async: false

  import ExUnit.CaptureIO
  import ExUnit.CaptureLog
  import Mimic

  alias Jidoka.Inference
  alias Jidoka.Inference.Client
  alias Jidoka.Inference.Usage.{Domain, Request}
  alias Jido.AI.InferenceClient.Selection

  setup :verify_on_exit!

  setup do
    handler_id = "inference-client-#{System.unique_integer([:positive])}"
    test_pid = self()

    :telemetry.attach(
      handler_id,
      [:jidoka, :inference, :request, :stop],
      fn event, measurements, metadata, _config ->
        send(test_pid, {:inference_event, event, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    :ok
  end

  test "Jidoka's inference client implements the complete Jido interface" do
    assert Selection.client!(%{jido_ai_inference_client: Client}) == Client

    override = Jido.AI.InferenceClient.ReqLLM
    selected = Selection.client!(%{jido_ai_inference_client: override})
    assert selected == override

    model = "openai:gpt-5-mini"
    result = {:ok, response(model, "Hello")}
    expect(ReqLLM, :generate_text, fn ^model, "Hello", [] -> result end)

    assert selected.generate_text(model, "Hello", []) == result
    assert {:ok, []} = Inference.list_usage()

    assert Enum.sort(Client.__info__(:functions)) ==
             Enum.sort(Jido.AI.InferenceClient.behaviour_info(:callbacks))
  end

  test "text and structured generation forward inputs and preserve results" do
    model = "openai:gpt-5-mini"
    opts = [max_tokens: 2]
    schema = [answer: [type: :string]]
    result = {:ok, response(model, "Hello")}

    expect(ReqLLM, :generate_text, fn ^model, "Hello", ^opts -> result end)
    expect(ReqLLM, :generate_object, fn ^model, "Hello", ^schema, ^opts -> result end)

    assert Client.generate_text(model, "Hello", opts) == result
    assert Client.generate_object(model, "Hello", schema, opts) == result
    assert {:ok, records} = Inference.list_usage()
    assert Enum.sort(Enum.map(records, & &1.operation)) == ["generate_object", "generate_text"]
    assert Enum.all?(records, &(&1.total_tokens == 5))
  end

  for {operation, arguments} <- [
        generate_image: ["Draw a cube"],
        generate_video: ["Rotate the cube"],
        query_video: ["task-1"],
        wait_video: ["task-1"],
        retrieve_video_file: ["video-1"],
        upload_video_file: [<<1, 2, 3>>],
        rerank: [],
        compact_context: [[ReqLLM.Context.user("Summarize this conversation")]],
        ocr: [<<1, 2, 3>>],
        ocr_file: ["document.pdf"],
        transcribe: [<<1, 2, 3>>],
        transcribe_detailed: [<<1, 2, 3>>],
        speak: ["Read this text"],
        speak_detailed: ["Read this text"]
      ] do
    @tag operation: operation, arguments: arguments
    test "#{operation} forwards the request and records a provider rejection", tags do
      %{operation: operation, arguments: arguments} = tags
      model = "openai:gpt-5-mini"
      opts = [api_key: "fixture"]
      result = {:error, :provider_rejected}

      case arguments do
        [input] -> expect(ReqLLM, operation, fn ^model, ^input, ^opts -> result end)
        [] -> expect(ReqLLM, operation, fn ^model, ^opts -> result end)
      end

      assert apply(Client, operation, [model | arguments] ++ [opts]) == result

      assert {:ok, [%{model: ^model, operation: recorded, status: :error}]} =
               Inference.list_usage()

      assert recorded == Atom.to_string(operation)
    end
  end

  test "rejected streams record the failures without saving their prompts" do
    model = "openai:gpt-5-mini"
    messages = [ReqLLM.Context.user("Classify this report")]
    schema = [category: [type: :string]]

    expect(ReqLLM, :stream_object, fn ^model, ^messages, ^schema, _opts ->
      {:error, :provider_rejected}
    end)

    expect(ReqLLM, :stream_image, fn ^model, "Draw a cube", opts ->
      assert opts[:api_key] == "fixture"
      {:error, :provider_rejected}
    end)

    assert {:error, :provider_rejected} = Client.stream_object(model, messages, schema, [])

    assert {:error, :provider_rejected} =
             Client.stream_image(model, "Draw a cube", api_key: "fixture")

    assert {:ok, records} = Inference.list_usage()

    assert Enum.sort(Enum.map(records, &{&1.operation, &1.status})) ==
             [{"stream_image", :error}, {"stream_object", :error}]

    refute inspect(records) =~ "Classify this report"
    refute inspect(records) =~ "Draw a cube"
  end

  test "uses ReqLLM for hosted and unlisted Ollama models and records both requests" do
    local_model = "ollama:unlisted-test-model:latest"
    hosted_model = "openai:gpt-5-mini"
    opts = [req_http_options: [plug: {Req.Test, __MODULE__}]]

    Req.Test.stub(__MODULE__, fn conn ->
      assert conn.method == "POST"

      case {conn.host, conn.request_path} do
        {"127.0.0.1", "/v1/chat/completions"} ->
          assert %{"model" => "unlisted-test-model:latest"} = conn.body_params

          Req.Test.json(conn, %{
            id: "chatcmpl-test",
            model: "unlisted-test-model:latest",
            choices: [
              %{index: 0, message: %{role: "assistant", content: "OK"}, finish_reason: "stop"}
            ],
            usage: %{prompt_tokens: 3, completion_tokens: 2, total_tokens: 5}
          })

        {"api.openai.com", "/v1/responses"} ->
          assert %{"model" => "gpt-5-mini"} = conn.body_params

          Req.Test.json(conn, %{
            id: "resp-test",
            object: "response",
            model: "gpt-5-mini",
            status: "completed",
            output: [
              %{type: "message", role: "assistant", content: [%{type: "output_text", text: "OK"}]}
            ],
            usage: %{input_tokens: 3, output_tokens: 2, total_tokens: 5}
          })
      end
    end)

    capture_io(:stderr, fn ->
      assert {:ok, %ReqLLM.Response{}} = Client.generate_text(local_model, "Reply with OK.", opts)
    end)

    assert {:ok, %ReqLLM.Response{}} =
             Client.generate_text(hosted_model, "Reply with OK.", [api_key: "test-key"] ++ opts)

    assert {:ok, records} = Inference.list_usage()

    assert [{^local_model, :ok, 5}, {^hosted_model, :ok, 5}] =
             Enum.sort(Enum.map(records, &{&1.model, &1.status, &1.total_tokens}))
  end

  test "generation callbacks return errors for an unknown model" do
    model = "provider-that-does-not-exist:model-that-does-not-exist"

    assert {:error, _reason} = Client.generate_text(model, "Hello", [])
    assert {:error, _reason} = Client.stream_text(model, "Hello", [])

    assert {:error, _reason} =
             Client.generate_object(model, "Hello", [answer: [type: :string]], [])

    assert {:error, _reason} = Client.embed(model, "Hello", [])

    assert {:ok, records} = Inference.list_usage()
    assert length(records) == 4
    assert Enum.all?(records, &match?(%{status: :error, total_tokens: nil}, &1))
  end

  test "encodes persisted reasoning and the matching tool result in a streamed continuation" do
    model = "openai:gpt-6-luna"
    call = ReqLLM.ToolCall.new("call_inventory", "run_lua", ~s({"script":"return 1"}))

    assistant = %{
      ReqLLM.Context.assistant("", tool_calls: [call])
      | reasoning_details: [
          %{
            "index" => 0,
            "provider" => "openai",
            "format" => "openai-responses-v1",
            "encrypted?" => true,
            "signature" => "fixture",
            "provider_data" => %{"id" => "rs_inventory"}
          }
        ]
    }

    context =
      ReqLLM.Context.new([
        ReqLLM.Context.user("Read the inventory."),
        assistant,
        ReqLLM.Context.tool_result_message("run_lua", "call_inventory", %{"text" => "1"})
      ])

    expect(ReqLLM, :stream_text, fn ^model, context, _opts ->
      assert {:ok, request} =
               ReqLLM.Providers.OpenAI.ResponsesAPI.attach_stream(
                 %LLMDB.Model{provider: :openai, id: "gpt-6-luna"},
                 context,
                 [api_key: "fixture", provider_options: [store: false]],
                 nil
               )

      assert %{"input" => [_, reasoning, call, result]} = Jason.decode!(request.body)

      assert %{"type" => "reasoning", "id" => "rs_inventory", "encrypted_content" => "fixture"} =
               reasoning

      assert %{"type" => "function_call", "call_id" => "call_inventory"} = call
      assert %{"type" => "function_call_output", "call_id" => "call_inventory"} = result
      {:error, :offline_fixture}
    end)

    assert {:error, :offline_fixture} = Client.stream_text(model, context, [])
  end

  test "records the resolved model for inline model requests" do
    model = %{provider: :ollama, id: "local-alias:latest"}
    resolved = "ollama:installed-model:latest"
    result = {:ok, response(resolved, "Hello")}
    expect(ReqLLM, :generate_text, fn ^model, "Hello", [] -> result end)

    assert Client.generate_text(model, "Hello", []) == result

    assert {:ok, [%{model: ^resolved, provider: "ollama", total_tokens: 5}]} =
             Inference.list_usage()
  end

  test "uses the inline spec for results with usage and no model identity" do
    model = %{"provider" => "openai", "id" => "text-embedding-3-small"}

    expect(ReqLLM, :embed, fn ^model, "hello", [return_usage: true] ->
      {:ok, %{embedding: [0.1], usage: %{input_tokens: 2}}}
    end)

    assert {:ok, [0.1]} = Client.embed(model, "hello", [])

    assert {:ok, [%{model: "openai:text-embedding-3-small", provider: "openai", total_tokens: 2}]} =
             Inference.list_usage()
  end

  test "evaluation forwards inputs and records usage without the payload" do
    expect(ReqLLM, :evaluate, fn "openai:gpt-5-mini" = model,
                                 %{ticket: "refund"},
                                 %{urgent: %{type: :boolean, instructions: "Is this urgent?"}},
                                 [] ->
      {:ok, response(model, nil)}
    end)

    assert {:ok, %ReqLLM.Response{}} =
             Client.evaluate(
               "openai:gpt-5-mini",
               %{ticket: "refund"},
               %{urgent: %{type: :boolean, instructions: "Is this urgent?"}},
               []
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

    assert {:ok,
            [
              %{
                operation: "evaluate",
                provider: "openai",
                model: "openai:gpt-5-mini",
                status: :ok,
                input_tokens: 3,
                output_tokens: 2,
                total_tokens: 5,
                total_cost: nil
              } = record
            ]} = Inference.list_usage()

    assert record.duration_us >= 0
    assert %DateTime{} = record.inserted_at
    refute inspect(record) =~ "refund"
    refute inspect(record) =~ "Is this urgent?"
    refute inspect(record) =~ "done"
  end

  test "embedding preserves both result shapes and records usage" do
    expect(ReqLLM, :embed, 2, fn _model, "hello", [return_usage: true] ->
      {:ok, %{embedding: [0.1], usage: %{input_tokens: 2, output_tokens: 0}}}
    end)

    assert {:ok, [0.1]} =
             Client.embed("openai:text-embedding-3-small", "hello", [])

    assert_receive {:inference_event, _event, measurements, metadata}
    assert measurements.input_tokens == 2
    assert measurements.total_tokens == 2
    assert metadata.operation == :embed

    assert {:ok, [%{operation: "embed", total_tokens: 2}]} = Inference.list_usage()

    assert {:ok, %{embedding: [0.1], usage: %{input_tokens: 2}}} =
             Client.embed({:openai, "text-embedding-3-small", [return_usage: true]}, "hello", [])
  end

  test "records usage after a stream reports completion" do
    stub(ReqLLM, :stream_text, &fake_stream/3)

    assert {:ok, response} = Client.stream_text("openai:gpt-5-mini", "stream", [])
    assert {:ok, []} = Inference.list_usage()

    assert ["done"] = response |> ReqLLM.StreamResponse.tokens() |> Enum.to_list()

    assert {:ok, [%{operation: "stream_text", status: :ok, total_tokens: 6, total_cost: 0.01}]} =
             Inference.list_usage(1)

    # A second terminal observation with the same request ID preserves the first.
    assert :ok = response.cancel.()
    assert {:ok, [%{status: :ok, total_tokens: 6}]} = Inference.list_usage()
  end

  test "records stream errors and cancellations with unknown usage" do
    stub(ReqLLM, :stream_text, &fake_stream/3)

    assert {:error, :stream_failed} = Client.stream_text("openai:gpt-5-mini", "error", [])
    assert {:ok, response} = Client.stream_text("openai:gpt-5-mini", "stream", [])
    assert :ok = response.cancel.()

    assert {:ok,
            [
              %{status: :cancelled, total_tokens: nil},
              %{status: :error, total_tokens: nil}
            ]} = Inference.list_usage()

    assert {:error, :invalid_limit} = Inference.list_usage(0)
  end

  test "records an exception after a lazy stream starts" do
    stub(ReqLLM, :stream_text, &fake_stream/3)

    assert {:ok, response} = Client.stream_text("openai:gpt-5-mini", "terminal-error", [])
    assert {:ok, []} = Inference.list_usage()
    assert ["done"] = response |> ReqLLM.StreamResponse.tokens() |> Enum.to_list()

    assert {:ok, [%{operation: "stream_text", status: :error, total_tokens: nil}]} =
             Inference.list_usage()
  end

  test "an inference result survives a usage write failure" do
    model = "openai:gpt-5-mini"
    result = {:ok, response(model, "Hello")}
    expect(ReqLLM, :generate_text, fn ^model, "Hello", [] -> result end)

    expect(Ash, :create, fn Request, %{operation: "generate_text"}, opts ->
      assert opts[:action] == :record
      assert opts[:timeout] == 1_000
      {:error, :storage_unavailable}
    end)

    assert capture_log(fn -> assert Client.generate_text(model, "Hello", []) == result end) =~
             "Could not record inference usage"

    assert {:ok, []} = Inference.list_usage()
  end

  test "lists an existing record and adds no usage for a model lookup" do
    id = Ecto.UUID.generate()

    assert {:ok, %Request{}} =
             Ash.create(
               Request,
               %{id: id, operation: "embed", status: :ok, duration_us: 12, total_tokens: 2},
               action: :record,
               domain: Domain,
               authorize?: false
             )

    expect(ReqLLM, :evaluation_models, fn -> ["openai:gpt-5-mini"] end)
    assert Client.evaluation_models() == ["openai:gpt-5-mini"]
    assert {:ok, [%{id: ^id, operation: "embed", total_tokens: 2}]} = Inference.list_usage()
  end

  defp fake_stream(model, prompt, opts) when prompt in ["stream", "terminal-error"] do
    {:ok, model} = ReqLLM.model(model)
    context = ReqLLM.Telemetry.new_context(model, opts, mode: :stream)

    stream =
      Stream.resource(
        fn -> :ready end,
        fn
          :ready -> {[%ReqLLM.StreamChunk{type: :content, text: "done"}], :done}
          :done -> {:halt, :done}
        end,
        fn _state ->
          case prompt do
            "stream" ->
              ReqLLM.Telemetry.stop_request(context, nil,
                usage: %{input_tokens: 4, output_tokens: 2, total_cost: 0.01}
              )

            "terminal-error" ->
              ReqLLM.Telemetry.exception_request(context, :stream_failed)
          end
        end
      )

    {:ok,
     %ReqLLM.StreamResponse{
       stream: stream,
       model: model,
       context: ReqLLM.Context.new(),
       metadata_handle: nil,
       cancel: fn ->
         ReqLLM.Telemetry.stop_request(context, nil, finish_reason: :cancelled)
         :ok
       end
     }}
  end

  defp fake_stream(_model, _messages, _opts), do: {:error, :stream_failed}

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
