defmodule Jidoka.Actors.Seeds do
  @moduledoc """
  Loads the JSON Actor definitions in `priv/actors`.

  The loader validates the complete file set before it writes data. It records
  the same `actor.created` and `actor.enabled` events as the public Actor API.
  Existing Actors are not replaced.
  """

  alias Jidoka.Actors

  @doc "Imports all missing JSON Actor definitions."
  @spec load(keyword()) :: :ok | {:error, term()}
  def load(opts \\ []) do
    with {:ok, documents} <- actor_documents(opts),
         :ok <- unique_ids(documents),
         :ok <- validate(documents),
         :ok <- Actors.import_missing(documents) do
      :ok
    else
      {:error, _reason} = error -> error
    end
  end

  @doc "Reads the configured JSON Actor definitions without writing data."
  @spec actor_documents(keyword()) :: {:ok, [map()]} | {:error, term()}
  def actor_documents(opts \\ []) do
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

  @doc "Returns one JSON Actor definition by its external ID."
  @spec actor_document(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def actor_document(id, opts \\ [])

  def actor_document(id, opts) when is_binary(id) do
    with {:ok, documents} <- actor_documents(opts) do
      case Enum.find(documents, &(&1["id"] == id)) do
        nil -> {:error, :unknown_actor_template}
        document -> {:ok, document}
      end
    end
  end

  def actor_document(_id, _opts), do: {:error, :unknown_actor_template}

  @doc "Builds the permanent Jido Actor document with the selected name and model."
  @spec jido_document(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def jido_document(name, model) when is_binary(name) and is_binary(model) do
    path = Path.join([priv_dir(), "actors", "jido.json"])

    with {:ok, document} <- read_jido_template(path) do
      document =
        document
        |> Map.put("name", name)
        |> put_in(
          [
            "definition",
            "definition",
            "plugins",
            Access.at(0),
            "data",
            "config",
            "model"
          ],
          model
        )

      Actors.validate(document)
    end
  end

  def jido_document(_name, _model), do: {:error, :invalid_jido_actor_configuration}

  defp paths(opts) do
    case Keyword.get(opts, :paths) do
      nil -> Path.wildcard(Path.join([priv_dir(), "actors", "*.json"]))
      paths when is_list(paths) -> Enum.sort(paths)
    end
  end

  defp priv_dir, do: :jidoka |> :code.priv_dir() |> to_string()

  defp read_jido_template(path) do
    case read(path) do
      {:ok, document} -> {:ok, document}
      {:error, reason} -> {:error, {:invalid_seed_file, path, reason}}
    end
  end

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
      else: {:error, {:duplicate_seed_actor_ids, duplicates}}
  end

  defp validate(documents) do
    Enum.reduce_while(documents, :ok, fn document, :ok ->
      case Actors.validate(document) do
        {:ok, _document} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, {:invalid_seed_actor, document["id"], reason}}}
      end
    end)
  end
end
