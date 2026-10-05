defmodule Jidoka.Seeds do
  @moduledoc """
  Loads the JSON Agent definitions in `priv/jido`.

  The loader validates the complete file set before it writes data. It records
  the same `agent.created` and `agent.started` events as the public Agent API.
  Existing Agents are not replaced.
  """

  alias Jidoka.Agents

  @doc "Imports all missing JSON Agent definitions."
  @spec load(keyword()) :: :ok | {:error, term()}
  def load(opts \\ []) do
    with {:ok, documents} <- agent_documents(opts),
         :ok <- unique_ids(documents),
         :ok <- validate(documents),
         :ok <- Agents.import_missing(documents) do
      :ok
    else
      {:error, _reason} = error -> error
    end
  end

  @doc "Reads the configured JSON Agent definitions without writing data."
  @spec agent_documents(keyword()) :: {:ok, [map()]} | {:error, term()}
  def agent_documents(opts \\ []) do
    opts
    |> paths()
    |> Enum.reduce_while({:ok, []}, fn path, {:ok, documents} ->
      case read(path) do
        {:ok, document} -> {:cont, {:ok, [document | documents]}}
        {:error, reason} -> {:halt, {:error, {:invalid_seed_file, path, reason}}}
      end
    end)
    |> case do
      {:ok, documents} -> {:ok, Enum.reverse(documents)}
      {:error, _reason} = error -> error
    end
  end

  @doc "Returns one JSON Agent definition by its external ID."
  @spec agent_document(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def agent_document(id, opts \\ [])

  def agent_document(id, opts) when is_binary(id) do
    with {:ok, documents} <- agent_documents(opts) do
      case Enum.find(documents, &(&1["id"] == id)) do
        nil -> {:error, :unknown_agent_template}
        document -> {:ok, document}
      end
    end
  end

  def agent_document(_id, _opts), do: {:error, :unknown_agent_template}

  defp paths(opts) do
    case Keyword.get(opts, :paths) do
      nil -> Path.wildcard(Path.join([priv_dir(), "jido", "*.json"]))
      paths when is_list(paths) -> Enum.sort(paths)
    end
  end

  defp priv_dir, do: :jidoka |> :code.priv_dir() |> to_string()

  defp read(path) do
    with {:ok, bytes} <- File.read(path),
         {:ok, document} when is_map(document) <- Jason.decode(bytes) do
      {:ok, document}
    else
      {:ok, _value} -> {:error, :expected_json_object}
      {:error, reason} -> {:error, reason}
    end
  end

  defp unique_ids(documents) do
    duplicates =
      documents
      |> Enum.map(&Map.get(&1, "id"))
      |> Enum.reject(&is_nil/1)
      |> Enum.frequencies()
      |> Enum.filter(fn {_id, count} -> count > 1 end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    if duplicates == [],
      do: :ok,
      else: {:error, {:duplicate_seed_agent_ids, duplicates}}
  end

  defp validate(documents) do
    Enum.reduce_while(documents, :ok, fn document, :ok ->
      case Agents.validate(document) do
        {:ok, _document} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {:invalid_seed_agent, document["id"], reason}}}
      end
    end)
  end
end
