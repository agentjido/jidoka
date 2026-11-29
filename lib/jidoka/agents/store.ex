defmodule Jidoka.Agents.Store do
  @moduledoc false

  require Ash.Query

  alias Jidoka.Agents.{Domain, Revision}
  import Ecto.Query, only: [from: 2]

  @options [domain: Domain, authorize?: false]

  @doc "Writes the first definition revision for an Agent."
  def create(%{"id" => id} = document) do
    case head(id) do
      {:error, :agent_not_found} -> append(id, 1, document, nil, &create_result/2)
      {:ok, current} -> create_result(current, document)
      {:error, _} = error -> error
    end
  end

  @doc "Creates a new Agent and rejects any existing Agent with the same ID."
  def create_new(%{"id" => id} = document) do
    case head(id) do
      {:error, :agent_not_found} ->
        append(id, 1, document, nil, fn _, _ -> {:error, :agent_already_exists} end)

      {:ok, _current} ->
        {:error, :agent_already_exists}

      {:error, _reason} = error ->
        error
    end
  end

  @doc "Reads the current definition revision for an Agent."
  def head(id) do
    Revision
    |> Ash.Query.filter(agent_id == ^id)
    |> Ash.Query.sort(version: :desc)
    |> Ash.Query.limit(1)
    |> read_one(:agent_not_found)
  end

  @doc "Reads the saved definition revisions for an Agent."
  def history(id) do
    Revision
    |> Ash.Query.filter(agent_id == ^id)
    |> Ash.Query.sort(:version)
    |> Ash.read(@options)
    |> case do
      {:ok, []} -> {:error, :agent_not_found}
      {:ok, revisions} -> {:ok, Enum.map(revisions, &public/1)}
      {:error, _} -> {:error, :agent_storage_error}
    end
  end

  @doc "Reads a specific definition revision."
  def revision(id, version) do
    Revision
    |> Ash.Query.filter(agent_id == ^id and version == ^version)
    |> read_one(:agent_definition_version_not_found)
  end

  @doc "Lists current definition revisions."
  def list do
    query = from_revisions()
    {:ok, Enum.map(query, &public/1)}
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :agent_storage_error}
  end

  @doc "Counts saved Agents and revisions without reading their documents."
  def definition_counts do
    query =
      from revision in "jidoka_agent_revision",
        select: %{
          agent_count: count(revision.agent_id, :distinct),
          revision_count: count()
        }

    {:ok, Jidoka.Storage.repo().one!(query)}
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :agent_storage_error}
  end

  @doc "Writes a revision with a stream version check."
  def revise(id, document, expected, restored_from \\ nil) do
    with {:ok, current} <- head(id) do
      case current do
        %{stream_version: ^expected, document: ^document} ->
          {:ok, current}

        %{stream_version: ^expected} ->
          version = expected + 1

          append(id, version, document, restored_from, fn saved, _ ->
            change_result(saved, expected, document, restored_from)
          end)

        _ ->
          change_result(current, expected, document, restored_from)
      end
    end
  end

  @doc "Writes a new revision from an earlier source revision."
  def restore(id, version, expected) do
    with {:ok, revision} <-
           revision(id, version) do
      revise(id, revision.document, expected, version)
    end
  end

  @doc "Appends the exact reviewed document only if the reviewed base is still current."
  def approve_change(id, document, expected) do
    with {:ok, current} <- head(id) do
      conflict = fn saved, _document ->
        {:error, {:agent_stream_conflict, saved.stream_version}}
      end

      if current.stream_version == expected,
        do: append(id, expected + 1, document, nil, conflict),
        else: conflict.(current, document)
    end
  end

  defp from_revisions do
    repo = Jidoka.Storage.repo()

    heads =
      from revision in "jidoka_agent_revision",
        group_by: revision.agent_id,
        select: %{agent_id: revision.agent_id, version: max(revision.version)}

    query =
      from revision in "jidoka_agent_revision",
        join: head in subquery(heads),
        on: revision.agent_id == head.agent_id and revision.version == head.version,
        order_by: revision.agent_id,
        select: %{
          agent_id: revision.agent_id,
          version: revision.version,
          document: type(revision.document, :map),
          restored_from: revision.restored_from,
          inserted_at: type(revision.inserted_at, :utc_datetime_usec)
        }

    repo.all(query)
  end

  defp read_one(query, missing) do
    case Ash.read_one(query, @options) do
      {:ok, nil} -> {:error, missing}
      {:ok, revision} -> {:ok, public(revision)}
      {:error, _} -> {:error, :agent_storage_error}
    end
  end

  defp append(id, version, document, restored_from, on_conflict) do
    attrs = %{agent_id: id, version: version, document: document, restored_from: restored_from}

    case Ash.create(Revision, attrs, Keyword.put(@options, :action, :append)) do
      {:ok, revision} ->
        {:ok, public(revision)}

      {:error, _} ->
        case head(id) do
          {:ok, current} when current.stream_version >= version -> on_conflict.(current, document)
          _ -> {:error, :agent_storage_error}
        end
    end
  end

  defp create_result(%{stream_version: 1, document: document} = current, document),
    do: {:ok, current}

  defp create_result(_current, _document), do: {:error, :agent_already_exists}

  defp change_result(current, expected, document, restored_from) do
    if current.stream_version == expected + 1 and current.document == document and
         Map.get(current, :restored_from_definition_version) == restored_from do
      {:ok, current}
    else
      {:error, {:agent_stream_conflict, current.stream_version}}
    end
  end

  defp public(revision) do
    view = %{
      id: revision.agent_id,
      document: revision.document,
      stream_version: revision.version,
      definition_version: revision.version,
      created_at: revision.inserted_at
    }

    case revision.restored_from do
      nil -> view
      version -> Map.put(view, :restored_from_definition_version, version)
    end
  end
end
