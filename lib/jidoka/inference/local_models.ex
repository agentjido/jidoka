defmodule Jidoka.Inference.LocalModels do
  @moduledoc false

  alias Jidoka.Inference.LocalServers

  # Ollama tags are installation-specific and need not exist in LLMDB.
  # The local server, rather than the tag name, supplies capability evidence.
  def resolve(model, opts \\ [])

  def resolve("ollama:" <> id, opts) when byte_size(id) in 1..255 do
    show = Keyword.get(opts, :ollama_show, &show/1)

    with {:ok, %{"capabilities" => capabilities}} when is_list(capabilities) <- show.(id),
         true <- "completion" in capabilities and "tools" in capabilities do
      ReqLLM.model(%{
        provider: :ollama,
        id: id,
        base_url: endpoint() <> "/v1",
        capabilities: %{
          chat: true,
          tools: %{enabled: true},
          reasoning: %{enabled: "thinking" in capabilities}
        }
      })
    else
      _other -> {:error, :incompatible_model}
    end
  rescue
    _error -> {:error, :incompatible_model}
  end

  def resolve(_model, _opts), do: {:error, :incompatible_model}

  def input("ollama:" <> _id = model), do: resolve(model)
  def input(model), do: {:ok, model}

  defp endpoint, do: Enum.find(LocalServers.all(), &(&1.id == :ollama)).endpoint

  defp show(id) do
    case Req.post(endpoint() <> "/api/show",
           json: %{model: id},
           retry: false,
           receive_timeout: 2_000,
           connect_options: [timeout: 500]
         ) do
      {:ok, %{status: 200, body: body}} -> {:ok, body}
      _other -> {:error, :unavailable}
    end
  end
end
