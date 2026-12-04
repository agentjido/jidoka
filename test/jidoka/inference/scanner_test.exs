defmodule Jidoka.Inference.ScannerTest do
  use ExUnit.Case, async: false

  @moduletag :unit

  alias Jidoka.Inference
  alias Jidoka.Inference.Scanner

  test "uses the configured Ollama base URL for inventory and capability checks" do
    original = Application.fetch_env(:req_llm, :ollama)

    on_exit(fn ->
      case original do
        {:ok, config} -> Application.put_env(:req_llm, :ollama, config)
        :error -> Application.delete_env(:req_llm, :ollama)
      end
    end)

    Application.put_env(:req_llm, :ollama, base_url: "http://test:fake@localhost:21434/proxy/v1/")
    caller = self()

    detected =
      Scanner.scan(:local,
        http_get: fn url, _opts ->
          send(caller, {:get, url})
          {:ok, %{status: 200, body: %{"models" => [%{"name" => "team-chat:latest"}]}}}
        end
      )

    assert_received {:get, "http://test:fake@localhost:21434/proxy/api/tags"}

    assessment =
      Inference.scan(
        scan: detected,
        available_models: fn _opts -> [] end,
        provider_sources: %{},
        settings: %{},
        http_post: fn url, opts ->
          send(caller, {:post, url, opts[:json]})
          {:ok, %{status: 200, body: %{"capabilities" => ["completion", "tools"]}}}
        end
      )

    assert_received {:post, "http://test:fake@localhost:21434/proxy/api/show",
                     %{model: "team-chat:latest"}}

    assert [%{id: :ollama, endpoint: "http://localhost:21434/proxy"} | _] =
             assessment.local_servers

    assert [%{id: "ollama:team-chat:latest"}] = assessment.models
  end

  test "normalizes harness and local model discovery without external calls" do
    harness_specs = [
      %{provider: :ready, name: "Ready Harness"},
      %{provider: :detected, name: "Detected Harness"},
      %{provider: :missing, name: "Missing Harness"},
      %{provider: :broken, name: "Broken Harness"}
    ]

    harness_status = fn
      :ready ->
        {:ok, %{installed: true, smoke_ready: true, authenticated: true, version: "1.2.3"}}

      :detected ->
        {:ok, %{installed: true, smoke_ready: false, authenticated: :unknown, version: nil}}

      :missing ->
        {:error, :not_found}

      :broken ->
        raise "broken harness probe"
    end

    local_llms = [
      %{id: :ready, name: "A Ready", url: "ready", list: "models", id_key: "name"},
      %{id: :empty, name: "B Empty", url: "empty", list: "data", id_key: "id"},
      %{id: :offline, name: "C Offline", url: "offline", list: "data", id_key: "id"},
      %{id: :broken, name: "D Broken", url: "broken", list: "data", id_key: "id"}
    ]

    http_get = fn
      "ready", opts ->
        assert opts[:retry] == false
        assert opts[:receive_timeout] == 750

        {:ok,
         %{
           status: 200,
           body: %{
             "models" => [
               %{"name" => "qwen3"},
               %{"name" => "qwen3"},
               %{"name" => "llama3"},
               %{"name" => 123},
               %{"other" => "ignored"}
             ]
           }
         }}

      "empty", _opts ->
        {:ok, %{status: 200, body: %{"data" => "not-a-list"}}}

      "offline", _opts ->
        {:ok, %{status: 503, body: %{}}}

      "broken", _opts ->
        raise "network adapter failed"
    end

    assert %{harnesses: harnesses, local_llms: local_models} =
             Scanner.scan(:connections,
               harness_specs: harness_specs,
               harness_status: harness_status,
               local_llms: local_llms,
               http_get: http_get
             )

    assert harnesses == [
             %{id: :detected, name: "Detected Harness", installed: true, ready: false},
             %{id: :ready, name: "Ready Harness", installed: true, ready: true}
           ]

    assert local_models == [
             %{id: :ready, ready: true, models: ["llama3", "qwen3", "qwen3"]},
             %{id: :empty, ready: false, models: []},
             %{id: :offline, ready: false, models: []},
             %{id: :broken, ready: false, models: []}
           ]
  end

  test "keeps the other discovery result when one detector cannot start" do
    assert %{harnesses: [], local_llms: [local]} =
             Scanner.scan(:connections,
               harness_specs: :invalid,
               local_llms: [
                 %{id: :local, name: "Local", url: "local", list: "data", id_key: "id"}
               ],
               http_get: fn "local", _opts ->
                 {:ok, %{status: 200, body: %{"data" => [%{"id" => "model"}]}}}
               end
             )

    assert local == %{id: :local, ready: true, models: ["model"]}
  end

  test "local inventory scan skips the harnesses" do
    parent = self()

    assert %{harnesses: [], local_llms: []} =
             Scanner.scan(:local,
               local_llms: [],
               harness_specs: [%{provider: :test, name: "Test harness"}],
               harness_status: fn _id -> send(parent, :checked_harness) end
             )

    refute_received :checked_harness
  end

  test "discovers all installed models with any known capabilities" do
    model = "ollama:ollama:latest"

    assessment =
      Inference.scan(
        scan: %{
          harnesses: [],
          local_llms: [
            %{
              id: :ollama,
              ready: true,
              models: ["ollama:latest", "embedding:latest", "ollama:latest"]
            },
            %{id: :lmstudio, ready: true, models: ["custom-model"]}
          ]
        },
        available_models: fn _opts -> ["openai:gpt-5-mini"] end,
        provider_sources: %{},
        settings: %{"models.local-chat" => model},
        http_post: fn _url, opts ->
          case opts[:json] do
            %{model: "ollama:latest"} ->
              {:ok,
               %{
                 status: 200,
                 body: %{
                   "capabilities" => ["completion", "tools"],
                   "template" => "private template"
                 }
               }}

            %{model: "embedding:latest"} ->
              {:ok, %{status: 200, body: %{"capabilities" => ["embedding"]}}}
          end
        end
      )

    assert [
             %{source: :environment, id: "openai:gpt-5-mini"},
             %{source: :local, id: ^model, capabilities: %{chat: true, tools: %{enabled: true}}},
             %{source: :local, id: "ollama:embedding:latest", capabilities: %{chat: false}},
             %{source: :local, id: "lmstudio:custom-model", capabilities: %{}}
           ] = assessment.models

    assert %{model: ^model, reason: :configured_alias} = assessment.recommendation

    assert [%{id: :ollama, models: ["ollama:latest", "embedding:latest"]} | _] =
             assessment.local_servers

    refute inspect(assessment) =~ "private template"
  end

  test "probes an unlisted model without consulting discovery" do
    model = "ollama:unlisted-tool-model:latest"

    assert :ok =
             Inference.verify(model,
               available_models: fn _opts -> flunk("probe used catalog discovery") end,
               http_post: fn _url, _opts -> flunk("probe used Ollama discovery") end,
               probe: fn ^model -> :ok end
             )
  end
end
