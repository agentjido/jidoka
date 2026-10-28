defmodule Jidoka.AIConnectionsTest do
  use ExUnit.Case, async: true

  alias Jidoka.AIConnections

  test "lists the supported local model servers" do
    assert Enum.map(AIConnections.local_model_servers(), & &1.id) == [:ollama, :lmstudio]
  end

  test "accepts one ready Harness client" do
    scan = %{
      harnesses: [
        %{
          id: :codex,
          name: "Codex",
          installed: true,
          ready: true,
          authenticated: :unknown,
          version: "codex 1.0"
        }
      ],
      local_llms: []
    }

    assert AIConnections.usable?(scan)
  end

  test "accepts one ready local LLM" do
    scan = %{
      harnesses: [],
      local_llms: [%{id: :ollama, name: "Ollama", ready: true, models: ["qwen3"]}]
    }

    assert AIConnections.usable?(scan)
  end

  test "rejects an empty scan" do
    refute AIConnections.usable?(%{harnesses: [], local_llms: []})
  end
end
