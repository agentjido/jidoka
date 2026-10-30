defmodule Jidoka.InferenceTest do
  use ExUnit.Case, async: true

  alias Jidoka.Inference
  alias Jidoka.Inference.Assessment

  @empty_scan %{harnesses: [], local_llms: []}

  test "lists catalog models with configured and available state" do
    [model] =
      Inference.models(
        catalog_models: fn ->
          [%{id: "claude-haiku", provider: :anthropic, name: "Claude Haiku", capabilities: %{}}]
        end,
        connected_models: fn [] -> ["anthropic:claude-haiku"] end,
        settings: %{"models.default" => "anthropic:claude-haiku"},
        available_models: fn opts ->
          assert opts[:require] != []
          ["anthropic:claude-haiku"]
        end
      )

    assert model == %{
             id: "anthropic:claude-haiku",
             provider: "anthropic",
             name: "Claude Haiku",
             capabilities: %{},
             connected?: true,
             configured?: true,
             available?: true
           }
  end

  test "keeps configured models separate from the required chat contract" do
    assert Inference.connected_models(
             connected_models: fn [] -> ["openai:text-embedding-3-small"] end
           ) == ["openai:text-embedding-3-small"]

    assert Inference.available_models(available_models: fn _opts -> [] end) == []
  end

  test "merges built-in role aliases with saved model selections" do
    configured =
      Inference.configured_models(settings: %{"models.default" => "anthropic:claude-haiku-4-5"})

    assert configured["default"] == "anthropic:claude-haiku-4-5"
    assert is_binary(configured["fast"])
  end

  test "lists the supported local model servers" do
    assert Enum.map(Inference.local_model_servers(), & &1.id) == [:ollama, :lmstudio]
  end

  test "reports a ready harness but does not accept it as a chat model" do
    secret = "harness-secret-output"

    scan = %{
      harnesses: [
        %{
          id: :codex,
          name: secret,
          installed: true,
          ready: true,
          authenticated: :unknown,
          version: secret
        }
      ],
      local_llms: []
    }

    opts = [available_models: fn _opts -> [] end, provider_sources: %{}]

    refute Inference.usable?(scan, opts)

    assert %Assessment{recommendation: nil, findings: [finding]} =
             Inference.assess(scan, opts)

    assert finding == %{kind: :harness, id: :codex, name: "Codex", status: :ready}
    refute inspect(finding) =~ secret
  end

  test "rejects an unknown model on a ready local server" do
    scan = %{
      harnesses: [],
      local_llms: [%{id: :ollama, name: "Ollama", ready: true, models: ["qwen3"]}]
    }

    assessment =
      Inference.assess(scan,
        available_models: fn _opts -> ["ollama:llama3.2"] end,
        provider_sources: %{}
      )

    assert assessment.recommendation == nil

    assert assessment.models == [
             %{id: "ollama:qwen3", provider: "ollama", source: :local}
           ]

    assert [%{kind: :local_model_server, model_count: 1, status: :ready}] =
             assessment.findings
  end

  test "accepts a detected local model only when ReqLLM resolves the required contract" do
    scan = %{
      harnesses: [],
      local_llms: [%{id: :ollama, name: "ignored", ready: true, models: ["qwen3"]}]
    }

    assert %Assessment{
             recommendation: %{
               source: :local,
               provider: "ollama",
               model: "ollama:qwen3",
               label: "Recommended",
               reason: :provider_preference
             },
             models: [%{id: "ollama:qwen3", provider: "ollama", source: :local}]
           } =
             Inference.assess(scan,
               available_models: fn opts ->
                 assert opts[:require] == [
                          chat: true,
                          tools: true,
                          streaming_text: true,
                          streaming_tool_calls: true
                        ]

                 ["ollama:qwen3"]
               end,
               provider_sources: %{}
             )
  end

  test "selects the configured capable alias before another compatible model" do
    assessment =
      Inference.assess(@empty_scan,
        available_models: fn opts ->
          assert List.first(opts[:prefer]) == :anthropic
          ["openai:gpt-5-mini", "anthropic:claude-sonnet-4-5"]
        end,
        model_aliases: %{capable: "anthropic:claude-sonnet-4-5"},
        provider_sources: %{anthropic: :environment, openai: :stored}
      )

    assert assessment.recommendation == %{
             source: :environment,
             provider: "anthropic",
             model: "anthropic:claude-sonnet-4-5",
             label: "Recommended",
             reason: :capable_alias
           }

    assert assessment.models == [
             %{id: "openai:gpt-5-mini", provider: "openai", source: :stored},
             %{
               id: "anthropic:claude-sonnet-4-5",
               provider: "anthropic",
               source: :environment
             }
           ]
  end

  test "uses the provider-ordered fallback when the capable alias is unavailable" do
    assessment =
      Inference.assess(@empty_scan,
        available_models: fn _opts -> ["openai:gpt-5-mini", "groq:llama-3.3-70b-versatile"] end,
        model_aliases: %{capable: "anthropic:claude-sonnet-4-5"},
        provider_sources: %{openai: :stored, groq: :environment}
      )

    assert assessment.recommendation.model == "openai:gpt-5-mini"
    assert assessment.recommendation.source == :stored
    assert assessment.recommendation.reason == :provider_preference
  end

  test "returns no recommendation when no compatible provider is configured" do
    assessment =
      Inference.assess(@empty_scan,
        available_models: fn _opts -> [] end,
        provider_sources: %{}
      )

    assert assessment.recommendation == nil
    assert assessment.findings == []
    assert assessment.models == []
  end

  test "keeps unsafe local model identifiers out of model choices" do
    unsafe_model = "model name with spaces"

    assessment =
      Inference.assess(
        %{
          harnesses: [],
          local_llms: [
            %{id: :ollama, name: "Untrusted server name", ready: true, models: [unsafe_model]}
          ]
        },
        available_models: fn _opts -> [] end,
        provider_sources: %{}
      )

    refute inspect(assessment) =~ unsafe_model
    assert assessment.models == []

    assert assessment.findings == [
             %{
               kind: :local_model_server,
               id: :ollama,
               name: "Ollama",
               status: :ready,
               model_count: 1
             }
           ]
  end

  test "a successful bounded probe verifies a compatible model" do
    parent = self()

    assert :ok =
             Inference.verify("openai:gpt-5-mini",
               available_models: fn _opts -> ["openai:gpt-5-mini"] end,
               probe: fn model ->
                 send(parent, {:probed, model})
                 {:ok, :response_body_is_ignored}
               end
             )

    assert_receive {:probed, "openai:gpt-5-mini"}
  end

  test "the bounded probe reports a timeout without exposing a result" do
    assert {:error, :timeout} =
             Inference.verify("openai:gpt-5-mini",
               available_models: fn _opts -> ["openai:gpt-5-mini"] end,
               probe_timeout: 5,
               probe: fn _model ->
                 receive do
                   :continue -> :ok
                 end
               end
             )
  end

  test "the bounded probe maps rate limits to a stable secret-free error" do
    secret = "provider-secret-error-body"

    assert {:error, :rate_limited} =
             result =
             Inference.verify("openai:gpt-5-mini",
               available_models: fn _opts -> ["openai:gpt-5-mini"] end,
               probe: fn _model -> {:error, %{status: 429, response_body: secret}} end
             )

    refute inspect(result) =~ secret
  end

  test "an incompatible model never reaches the probe" do
    refute Inference.compatible?("openai:unknown",
             available_models: fn _opts -> [] end
           )

    assert {:error, :incompatible_model} =
             Inference.verify("openai:unknown",
               available_models: fn _opts -> [] end,
               probe: fn _model -> flunk("probe must not run") end
             )
  end
end
