defmodule Jidoka.Inference.ContractsTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jidoka.Inference
  alias Jidoka.Inference.Catalog

  test "probe default options reject an unknown model before a provider call" do
    model = "provider-that-does-not-exist:model-that-does-not-exist"

    assert {:error, :incompatible_model} = Inference.verify(model)
  end

  test "filters malformed and duplicate model specifications and keeps non-chat models" do
    invalid_provider = "provider_that_is_not_an_existing_atom"

    available =
      Catalog.available_models(
        available_models: fn [] ->
          [
            "openai:gpt-5-mini",
            "openai:text-embedding-3-small",
            "gpt-5-mini@openai",
            "missing-model-id:",
            ":missing-provider",
            invalid_provider <> ":model",
            123,
            nil
          ]
        end
      )

    assert available == ["openai:gpt-5-mini", "openai:text-embedding-3-small"]
  end

  test "validates alias names and skips malformed saved values" do
    assert {:ok, %{"default" => "openai:gpt-5-mini"}} =
             Inference.list_model_aliases(
               settings: %{
                 "models.default" => "openai:gpt-5-mini",
                 "models.invalid" => 123
               }
             )

    for name <- [nil, 123, "", "UPPER", "bad role", String.duplicate("a", 101)] do
      assert {:error, :invalid_model_role} = Inference.configure_model(name, "openai:gpt-5-mini")
    end

    assert {:error, :invalid_model} = Inference.configure_model(:default, :invalid)
  end

  test "normalizes probe failures without exposing provider details" do
    opts = [available_models: fn _opts -> ["openai:gpt-5-mini"] end]

    assert {:error, :unavailable} =
             Inference.verify(
               "openai:gpt-5-mini",
               Keyword.put(opts, :probe, fn _ -> raise "secret" end)
             )

    assert {:error, :unavailable} =
             Inference.verify(
               "openai:gpt-5-mini",
               Keyword.put(opts, :probe, fn _ -> throw(:secret) end)
             )

    assert {:error, :timeout} =
             Inference.verify(
               "openai:gpt-5-mini",
               Keyword.put(opts, :probe, fn _ -> {:error, :timeout} end)
             )

    assert {:error, :unavailable} =
             Inference.verify(
               "openai:gpt-5-mini",
               Keyword.put(opts, :probe, fn _ -> {:error, %{status: 503, body: "secret"}} end)
             )
  end

  test "preserves the timeout category when ReqLLM exhausts its request budget" do
    timeout = ReqLLM.Error.API.Timeout.exception(kind: :total, timeout: 50)

    assert {:error, :timeout} =
             Inference.verify("openai:gpt-5-mini",
               available_models: fn _opts -> ["openai:gpt-5-mini"] end,
               probe: fn _model -> {:error, timeout} end
             )
  end

  test "assesses remote and local model sources with all supported aliases" do
    scan = %{
      harnesses: [
        %{id: :codex, installed: true, ready: true},
        %{id: :offline_harness, installed: true, ready: false},
        %{id: "invalid", installed: true, ready: true}
      ],
      local_llms: [
        %{id: :lmstudio, ready: true, models: ["local-model"]},
        %{id: :vllm, ready: false, models: []},
        %{id: :custom_llm, ready: false, models: :invalid},
        %{id: "invalid", ready: true, models: []}
      ]
    }

    assessment =
      Inference.scan(
        scan: scan,
        available_models: fn _opts ->
          [
            "openrouter:small",
            "xai:fast",
            "lmstudio:local-model",
            "vllm:offline",
            "provider_that_is_not_an_existing_atom:model",
            "invalid"
          ]
        end,
        provider_sources: %{openrouter: :stored, xai: :environment},
        settings: %{"models.research" => "xai:fast"}
      )

    assert assessment.recommendation == %{
             source: :environment,
             provider: "xai",
             model: "xai:fast",
             reason: :configured_alias
           }

    assert Enum.any?(assessment.findings, &(&1.name == "OpenRouter"))
    assert Enum.any?(assessment.findings, &(&1.name == "xAI"))
    assert Enum.any?(assessment.findings, &(&1.name == "LM Studio"))
    assert Enum.any?(assessment.findings, &(&1.name == "vLLM"))
    refute Enum.any?(assessment.findings, &(&1.id == :custom_llm))
    assert Enum.any?(assessment.findings, &(&1.name == "Offline Harness"))

    refute Enum.any?(
             assessment.models,
             &(&1.id == "provider_that_is_not_an_existing_atom:model")
           )

    refute Enum.any?(assessment.models, &(&1.id == "invalid"))
    refute Enum.any?(assessment.models, &(&1.id == "vllm:offline"))
  end

  test "uses configured provider discovery and rejects an invalid settings fixture" do
    scan = %{harnesses: [], local_llms: []}

    assert %Jidoka.Inference.Assessment{} = Inference.scan(scan: scan)

    assessment =
      Inference.scan(
        scan: scan,
        available_models: fn _opts -> ["openai:gpt-5-mini"] end,
        provider_sources: %{},
        settings: :invalid
      )

    assert assessment.recommendation.reason == :preferred_provider
  end

  test "keeps ReqLLM execution calls inside the inference client" do
    root = Path.expand("../../..", __DIR__)
    allowed = Path.join(root, "lib/jidoka/inference/client.ex")

    call_pattern =
      ~r/ReqLLM\.(?:generate_text|stream_text|generate_object|generate_image|stream_image|generate_video|query_video|wait_video|retrieve_video_file|upload_video_file|stream_object|embed|rerank|compact_context|evaluate|evaluation_models|ocr|ocr_file|transcribe|transcribe_detailed|speak|speak_detailed)\b/

    violations =
      root
      |> Path.join("lib/**/*.ex")
      |> Path.wildcard()
      |> Enum.reject(&(&1 == allowed))
      |> Enum.filter(&(File.read!(&1) =~ call_pattern))

    assert violations == []
  end
end
