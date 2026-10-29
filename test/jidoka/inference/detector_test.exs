defmodule Jidoka.Inference.DetectorTest do
  use ExUnit.Case, async: true

  alias Jidoka.Inference.Detector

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
             Detector.scan(
               harness_specs: harness_specs,
               harness_status: harness_status,
               local_llms: local_llms,
               http_get: http_get
             )

    assert harnesses == [
             %{
               id: :detected,
               name: "Detected Harness",
               installed: true,
               ready: false,
               authenticated: :unknown,
               version: nil
             },
             %{
               id: :ready,
               name: "Ready Harness",
               installed: true,
               ready: true,
               authenticated: true,
               version: "1.2.3"
             }
           ]

    assert local_models == [
             %{id: :ready, name: "A Ready", ready: true, models: ["llama3", "qwen3"]},
             %{id: :empty, name: "B Empty", ready: false, models: []},
             %{id: :offline, name: "C Offline", ready: false, models: []},
             %{id: :broken, name: "D Broken", ready: false, models: []}
           ]
  end

  test "keeps the other discovery result when one detector cannot start" do
    assert %{harnesses: [], local_llms: [local]} =
             Detector.scan(
               harness_specs: :invalid,
               local_llms: [
                 %{id: :local, name: "Local", url: "local", list: "data", id_key: "id"}
               ],
               http_get: fn "local", _opts ->
                 {:ok, %{status: 200, body: %{"data" => [%{"id" => "model"}]}}}
               end
             )

    assert local == %{id: :local, name: "Local", ready: true, models: ["model"]}
  end
end
