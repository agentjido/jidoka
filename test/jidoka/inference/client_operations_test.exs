defmodule Jidoka.Inference.ClientOperationsTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.Inference.Client
  alias Jidoka.Inference.Usage.{Domain, Request}
  alias ReqLLM.Providers.OpenAI.ResponsesAPI

  @moduletag :unit

  test "provider adapters forward inputs and write a redacted failure record" do
    model = "openai:gpt-5-mini"
    opts = [api_key: "fixture"]
    result = {:error, :provider_rejected}

    operations = [
      generate_object: ["Classify", [category: [type: :string]]],
      stream_object: ["Classify", [category: [type: :string]]],
      stream_image: ["Draw a cube"],
      evaluate: [
        %{ticket: "refund"},
        %{urgent: %{type: :boolean, instructions: "Is this urgent?"}}
      ],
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
    ]

    for {operation, arguments} <- operations do
      name = Atom.to_string(operation)

      options = fn actual ->
        assert actual[:api_key] == opts[:api_key]
        assert Keyword.drop(actual, [:telemetry]) == opts
        result
      end

      case arguments do
        [input, extra] ->
          expect(ReqLLM, operation, fn ^model, ^input, ^extra, actual -> options.(actual) end)

        [input] ->
          expect(ReqLLM, operation, fn ^model, ^input, actual -> options.(actual) end)

        [] ->
          expect(ReqLLM, operation, fn ^model, actual -> options.(actual) end)
      end

      expect(Ash, :create, fn Request, attrs, request_opts ->
        assert %{operation: ^name, model: ^model, status: :error} = attrs

        assert [:duration_us, :id, :model, :operation, :provider, :status] ==
                 attrs |> Map.keys() |> Enum.sort()

        assert request_opts[:action] == :record
        assert request_opts[:domain] == Domain
        {:ok, %Request{}}
      end)

      assert apply(Client, operation, [model | arguments] ++ [opts]) == result, name
    end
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
               ResponsesAPI.attach_stream(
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

    expect(Ash, :create, fn Request,
                            %{operation: "stream_text", status: :error, model: ^model},
                            _opts ->
      {:ok, %Request{}}
    end)

    assert {:error, :offline_fixture} = Client.stream_text(model, context, api_key: "fixture")
  end

  test "preserves embedding result shape and does not record model listing" do
    model = "openai:text-embedding-3-small"
    detailed = {:ok, %{embedding: [0.1], usage: %{input_tokens: 2}}}

    expect(ReqLLM, :embed, fn ^model, "hello", opts ->
      assert opts[:return_usage]
      detailed
    end)

    expect(ReqLLM, :embed, fn {:openai, "text-embedding-3-small", [return_usage: true]},
                              "hello",
                              opts ->
      assert opts[:return_usage]
      detailed
    end)

    expect(ReqLLM, :embed, fn ^model, "hello", _opts -> {:error, :provider_unavailable} end)

    expect(Ash, :create, 2, fn Request,
                               %{operation: "embed", model: ^model, status: :ok},
                               _opts ->
      {:ok, %Request{}}
    end)

    expect(Ash, :create, fn Request, %{operation: "embed", status: :error}, _opts ->
      {:ok, %Request{}}
    end)

    assert Client.embed(model, "hello", api_key: "fixture") == {:ok, [0.1]}

    assert Client.embed({:openai, "text-embedding-3-small", [return_usage: true]}, "hello",
             api_key: "fixture"
           ) == detailed

    assert Client.embed(model, "hello", api_key: "fixture") == {:error, :provider_unavailable}

    stub(Ash, :create, fn _resource, _attrs, _opts ->
      flunk("model discovery wrote a usage record")
    end)

    expect(ReqLLM, :evaluation_models, fn -> [model] end)
    assert Client.evaluation_models() == [model]
  end
end
