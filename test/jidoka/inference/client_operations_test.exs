defmodule Jidoka.Inference.ClientOperationsTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.Inference.Client
  alias Jidoka.Inference.Usage.{Domain, Request}

  @moduletag :unit

  test "provider adapters forward inputs and write a redacted failure record" do
    model = "openai:gpt-5-mini"
    opts = [api_key: "fixture"]
    result = {:error, :provider_rejected}

    operations = [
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

      case arguments do
        [input] -> expect(ReqLLM, operation, fn ^model, ^input, ^opts -> result end)
        [] -> expect(ReqLLM, operation, fn ^model, ^opts -> result end)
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
end
