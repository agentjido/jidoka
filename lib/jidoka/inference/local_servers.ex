defmodule Jidoka.Inference.LocalServers do
  @moduledoc false

  @servers [
    %{
      id: :ollama,
      name: "Ollama",
      endpoint: "http://127.0.0.1:11434",
      url: "http://127.0.0.1:11434/api/tags",
      list: "models",
      id_key: "name"
    },
    %{
      id: :lmstudio,
      name: "LM Studio",
      endpoint: "http://127.0.0.1:1234",
      url: "http://127.0.0.1:1234/v1/models",
      list: "data",
      id_key: "id"
    },
    %{
      id: :vllm,
      name: "vLLM",
      endpoint: "http://127.0.0.1:8000",
      url: "http://127.0.0.1:8000/v1/models",
      list: "data",
      id_key: "id"
    }
  ]

  @spec all() :: [map()]
  def all, do: @servers

  @spec public() :: [map()]
  def public, do: Enum.map(@servers, &Map.take(&1, [:id, :name, :endpoint]))
end
