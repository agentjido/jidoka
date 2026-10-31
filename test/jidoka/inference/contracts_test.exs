defmodule Jidoka.Inference.ContractsTest do
  use ExUnit.Case, async: true

  alias Jidoka.Inference
  alias Jidoka.Inference.Probe

  test "generation delegates return closed errors for an unknown model" do
    model = "provider-that-does-not-exist:model-that-does-not-exist"

    assert {:error, _reason} = Inference.generate_text(model, "Hello")
    assert {:error, _reason} = Inference.stream_text(model, "Hello")

    assert {:error, _reason} =
             Inference.generate_object(model, "Hello", answer: [type: :string])

    assert {:error, _reason} = Inference.embed(model, "Hello")
  end

  test "probe default options reject an unknown model before a provider call" do
    model = "provider-that-does-not-exist:model-that-does-not-exist"

    refute Probe.compatible?(model)
    assert {:error, :incompatible_model} = Probe.verify(model)
  end

  test "filters malformed and duplicate model specifications" do
    invalid_provider = "provider_that_is_not_an_existing_atom"

    connected =
      Inference.connected_models(
        connected_models: fn [] ->
          [
            "openai:gpt-5-mini",
            "openai:gpt-5-mini",
            "missing-model-id:",
            ":missing-provider",
            invalid_provider <> ":model",
            123,
            nil
          ]
        end
      )

    assert connected == ["openai:gpt-5-mini"]
  end

  test "ignores malformed catalog records" do
    assert [model] =
             Inference.models(
               catalog_models: fn ->
                 [
                   nil,
                   %{},
                   %{id: 123, provider: :openai},
                   %{id: "wrong-provider-type", provider: "openai"},
                   %{id: "gpt-5-mini", provider: :openai}
                 ]
               end,
               connected_models: fn [] -> [] end,
               available_models: fn _opts -> [] end,
               settings: %{}
             )

    assert model.id == "openai:gpt-5-mini"
    assert model.name == "gpt-5-mini"
    assert model.capabilities == nil
    refute model.connected?
    refute model.configured?
    refute model.available?
  end

  test "validates model roles and ignores malformed saved settings" do
    configured =
      Inference.configured_models(
        settings: %{
          "models.default" => "openai:gpt-5-mini",
          "models.invalid" => 123,
          "other.key" => "openai:ignored"
        }
      )

    assert configured["default"] == "openai:gpt-5-mini"
    refute Map.has_key?(configured, "invalid")

    assert {:ok, "openai:gpt-5-mini"} =
             Inference.configured_model(:default,
               settings: %{"models.default" => "openai:gpt-5-mini"}
             )

    assert {:error, :model_not_configured} =
             Inference.configured_model("missing", settings: %{})

    for role <- [nil, 123, "", "UPPER", "bad role", String.duplicate("a", 101)] do
      assert {:error, :invalid_model_role} = Inference.configured_model(role, settings: %{})
    end

    assert is_map(Inference.configured_models(settings: :invalid))
    assert {:error, :invalid_model} = Inference.configure_model(:default, :invalid)
    assert is_list(Inference.configured_providers())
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
      Inference.assess(scan,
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
        model_aliases: [fast: "xai:fast"]
      )

    assert assessment.recommendation == %{
             source: :environment,
             provider: "xai",
             model: "xai:fast",
             label: "Recommended",
             reason: :fast_alias
           }

    assert Enum.any?(assessment.findings, &(&1.name == "OpenRouter"))
    assert Enum.any?(assessment.findings, &(&1.name == "xAI"))
    assert Enum.any?(assessment.findings, &(&1.name == "LM Studio"))
    assert Enum.any?(assessment.findings, &(&1.name == "vLLM"))
    assert Enum.any?(assessment.findings, &(&1.name == "Custom Llm"))
    assert Enum.any?(assessment.findings, &(&1.name == "Offline Harness"))

    refute Enum.any?(
             assessment.models,
             &(&1.id == "provider_that_is_not_an_existing_atom:model")
           )

    refute Enum.any?(assessment.models, &(&1.id == "invalid"))
    refute Enum.any?(assessment.models, &(&1.id == "vllm:offline"))
  end

  test "uses configured provider discovery and rejects an invalid alias container" do
    scan = %{harnesses: [], local_llms: []}

    assert %Jidoka.Inference.Assessment{} = Inference.assess(scan)

    assessment =
      Inference.assess(scan,
        available_models: fn _opts -> ["openai:gpt-5-mini"] end,
        provider_sources: %{},
        model_aliases: :invalid
      )

    assert assessment.recommendation.reason == :provider_preference

    assert Inference.usable?(scan,
             available_models: fn _opts -> ["openai:gpt-5-mini"] end,
             provider_sources: %{}
           )
  end

  test "keeps ReqLLM execution calls inside the inference transport" do
    root = Path.expand("../../..", __DIR__)
    allowed = Path.join(root, "lib/jidoka/inference/transport/req_llm.ex")

    call_pattern =
      ~r/ReqLLM\.(?:generate_text|stream_text|generate_object|generate_image|stream_image|generate_video|query_video|wait_video|retrieve_video_file|upload_video_file|stream_object|embed|rerank|compact_context|evaluate|evaluation_models|ocr|ocr_file|transcribe|transcribe_detailed|speak|speak_detailed)\s*\(/

    violations =
      root
      |> Path.join("lib/**/*.ex")
      |> Path.wildcard()
      |> Enum.reject(&(&1 == allowed))
      |> Enum.filter(&(File.read!(&1) =~ call_pattern))

    assert violations == []
  end
end
