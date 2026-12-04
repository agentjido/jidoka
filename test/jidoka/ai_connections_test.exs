defmodule Jidoka.InferenceTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jidoka.Inference
  alias Jidoka.Inference.Assessment

  @empty_scan %{harnesses: [], local_llms: []}

  test "lists the supported local model servers" do
    assert %Assessment{local_servers: servers, findings: [], models: [], recommendation: nil} =
             Inference.scan(mode: :local, refresh?: false)

    assert Enum.map(servers, & &1.id) == [:ollama, :lmstudio, :vllm]
    assert Enum.all?(servers, &match?(%{endpoint: "http://" <> _, ready: false, models: []}, &1))
  end

  test "reports a ready harness and offers it as a chat model" do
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

    assert %Assessment{
             recommendation: %{model: "codex:default", source: :harness, reason: :agent_cli},
             models: [%{id: "codex:default", provider_name: "Codex", source: :harness}],
             findings: [finding]
           } = Inference.scan(Keyword.put(opts, :scan, scan))

    not_ready =
      update_in(scan.harnesses, &Enum.map(&1, fn harness -> %{harness | ready: false} end))

    assert %Assessment{recommendation: nil, models: []} =
             Inference.scan(Keyword.put(opts, :scan, not_ready))

    assert finding == %{kind: :harness, id: :codex, name: "Codex", status: :ready}
    refute inspect(finding) =~ secret
  end

  test "discovers plain text models on a ready local server" do
    scan = %{
      harnesses: [],
      local_llms: [%{id: :ollama, name: "Ollama", ready: true, models: ["qwen3"]}]
    }

    assessment =
      Inference.scan(
        scan: scan,
        available_models: fn _opts -> ["ollama:llama3.2"] end,
        provider_sources: %{},
        http_post: fn _url, opts ->
          assert opts[:json] == %{model: "qwen3"}
          {:ok, %{status: 200, body: %{"capabilities" => ["completion"]}}}
        end
      )

    assert %{model: "ollama:qwen3"} = assessment.recommendation

    assert [%{id: "ollama:qwen3", capabilities: %{chat: true, tools: %{enabled: false}}}] =
             assessment.models

    assert [%{id: :ollama, models: ["qwen3"]} | _] = assessment.local_servers

    assert [%{kind: :local_model_server, model_count: 1, status: :ready}] =
             assessment.findings
  end

  test "includes installed catalog models without requiring capabilities" do
    scan = %{
      harnesses: [],
      local_llms: [%{id: :ollama, name: "ignored", ready: true, models: ["qwen3"]}]
    }

    assert %Assessment{
             recommendation: %{
               source: :local,
               provider: "ollama",
               model: "ollama:qwen3",
               reason: :local_server
             },
             models: [%{id: "ollama:qwen3", provider: "ollama", source: :local}]
           } =
             Inference.scan(
               scan: scan,
               available_models: fn [] -> ["ollama:qwen3"] end,
               http_post: fn _url, _opts ->
                 flunk("catalog entries need no local metadata probe")
               end,
               provider_sources: %{},
               settings: %{}
             )
  end

  test "prefers alias matches and uses candidate order when more than one alias matches" do
    assessment =
      Inference.scan(
        scan: @empty_scan,
        available_models: fn [] ->
          ["openai:gpt-5-mini", "anthropic:claude-sonnet-4-5", "google:gemini-2.5-pro"]
        end,
        settings: %{
          "models.research" => "google:gemini-2.5-pro",
          "models.quick-chat" => "anthropic:claude-sonnet-4-5"
        },
        provider_sources: %{anthropic: :environment, openai: :stored}
      )

    assert assessment.recommendation == %{
             source: :environment,
             provider: "anthropic",
             model: "anthropic:claude-sonnet-4-5",
             reason: :configured_alias
           }

    assert [
             %{id: "openai:gpt-5-mini", provider: "openai", source: :stored},
             %{id: "anthropic:claude-sonnet-4-5", provider: "anthropic", source: :environment},
             %{id: "google:gemini-2.5-pro", provider: "google", source: :environment}
           ] = assessment.models
  end

  test "uses the saved key when the alias is unavailable" do
    assessment =
      Inference.scan(
        scan: @empty_scan,
        available_models: fn _opts -> ["openai:gpt-5-mini", "groq:llama-3.3-70b-versatile"] end,
        settings: %{"models.research" => "anthropic:claude-sonnet-4-5"},
        provider_sources: %{openai: :stored, groq: :environment}
      )

    assert assessment.recommendation.model == "openai:gpt-5-mini"
    assert assessment.recommendation.source == :stored
    assert assessment.recommendation.reason == :saved_key
  end

  test "returns no recommendation when no provider is configured" do
    assessment =
      Inference.scan(
        scan: @empty_scan,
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
      Inference.scan(
        scan: %{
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
               status: :unavailable,
               model_count: 0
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

  test "a malformed model reference never reaches the probe" do
    assert {:error, :incompatible_model} =
             Inference.verify("openai:",
               probe: fn _model -> flunk("probe must not run") end
             )
  end
end
