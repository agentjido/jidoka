defmodule Jidoka.Inference.LocalModelsTest do
  use ExUnit.Case, async: true

  alias Jidoka.Inference.{Catalog, LocalModels, Probe}

  test "resolves an installed tool model without a catalog entry" do
    opts = [
      available_models: fn _ -> [] end,
      ollama_show: fn "installation-specific:latest" ->
        {:ok, %{"capabilities" => ["completion", "tools", "thinking"]}}
      end
    ]

    model = "ollama:installation-specific:latest"
    assert Catalog.compatible?(model, opts)
    assert Probe.compatible?(model, opts)

    assert {:ok, %LLMDB.Model{provider: :ollama, id: "installation-specific:latest"} = resolved} =
             LocalModels.resolve(model, opts)

    assert resolved.base_url == "http://127.0.0.1:11434/v1"
    assert resolved.capabilities.tools.enabled
    assert resolved.capabilities.reasoning.enabled
    assert :ok = Probe.verify(model, Keyword.put(opts, :probe, fn ^model -> :ok end))
  end

  test "does not infer tool support from a model name or server availability" do
    for result <- [{:ok, %{"capabilities" => ["completion"]}}, {:ok, %{}}, {:error, :not_found}] do
      opts = [available_models: fn _ -> [] end, ollama_show: fn _ -> result end]
      refute Catalog.compatible?("ollama:tools-in-name:latest", opts)
      assert {:error, :incompatible_model} = Probe.verify("ollama:tools-in-name:latest", opts)
    end
  end
end
