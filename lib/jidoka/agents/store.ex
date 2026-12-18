defmodule Jidoka.Agents.Store do
  @moduledoc false

  require Ash.Query

  alias Jidoka.Agents.{Domain, Revision}
  import Ecto.Query, only: [from: 2]

  @options [domain: Domain, authorize?: false]
  @code_owner_key "_jidoka_code_owner"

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

      {:ok, %{code_owner: _owner}} ->
        {:error, :code_owned_agent}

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
  def revise(id, document, expected, restored_from \\ nil, selection \\ :unbound) do
    with {:ok, current} <- head(id),
         :ok <- require_editable(current),
         :ok <- require_selection(current, selection) do
      id_or_nil = if selection == :unbound, do: nil, else: selection

      result = fn saved, _ ->
        change_result(saved, expected, document, restored_from, id_or_nil)
      end

      cond do
        current.stream_version != expected ->
          result.(current, document)

        current.document == document and Map.get(current, :inference_connection_id) == id_or_nil ->
          {:ok, current}

        true ->
          append(id, expected + 1, document, restored_from, result, id_or_nil)
      end
    end
  end

  # A document-only edit cannot transfer or remove a trusted selection.
  defp require_selection(%{inference_connection_id: _}, :unbound),
    do: {:error, :inference_connection_denied}

  defp require_selection(_, _), do: :ok

  @doc "Writes a new revision from an earlier source revision."
  def restore(id, version, expected) do
    with {:ok, revision} <-
           revision(id, version) do
      revise(
        id,
        revision.document,
        expected,
        version,
        Map.get(revision, :inference_connection_id)
      )
    end
  end

  @doc "Appends the exact reviewed document only if the reviewed base is still current."
  def approve_change(id, document, expected) do
    with {:ok, current} <- head(id),
         :ok <- require_editable(current),
         :ok <- require_selection(current, :unbound) do
      conflict = fn saved, _document ->
        {:error, {:agent_stream_conflict, saved.stream_version}}
      end

      if current.stream_version == expected,
        do: append(id, expected + 1, document, nil, conflict),
        else: conflict.(current, document)
    end
  end

  def require_editable(%{code_owner: _owner}), do: {:error, :code_owned_agent}
  def require_editable(_revision), do: :ok

  @doc "Appends declarations after the caller has checked every existing head."
  def write_declarations(_owner, []), do: :ok

  def write_declarations(owner, changes) do
    repo = Jidoka.Storage.repo()

    repo.transact(fn ->
      Enum.reduce_while(changes, {:ok, :ok}, fn change, result ->
        write_declaration(owner, change, result)
      end)
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, _reason} = error -> error
    end
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :agent_storage_error}
  end

  defp write_declaration(owner, {id, version, document, module}, result) do
    ownership = %{"app" => owner, "module" => Atom.to_string(module)}
    document = Map.put(document, @code_owner_key, ownership)

    case append(id, version, document, nil, &declaration_conflict/2) do
      {:ok, _revision} -> {:cont, result}
      {:error, reason} -> {:halt, {:error, {:agent_declaration_failed, id, reason}}}
    end
  end

  defp declaration_conflict(current, _document),
    do: {:error, {:agent_stream_conflict, current.stream_version}}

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
          inference_connection_id: revision.inference_connection_id,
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

  defp append(id, version, document, restored_from, on_conflict, connection \\ nil) do
    attrs = %{
      agent_id: id,
      version: version,
      document: document,
      restored_from: restored_from
    }

    attrs = if connection, do: Map.put(attrs, :inference_connection_id, connection), else: attrs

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

  defp create_result(%{code_owner: _owner}, _document), do: {:error, :code_owned_agent}

  defp create_result(%{stream_version: 1, document: document} = current, document),
    do: {:ok, current}

  defp create_result(_current, _document), do: {:error, :agent_already_exists}

  defp change_result(%{code_owner: _owner}, _expected, _document, _restored_from, _connection),
    do: {:error, :code_owned_agent}

  defp change_result(current, expected, document, restored_from, connection) do
    if current.stream_version == expected + 1 and current.document == document and
         Map.get(current, :inference_connection_id) == connection and
         Map.get(current, :restored_from_definition_version) == restored_from do
      {:ok, current}
    else
      {:error, {:agent_stream_conflict, current.stream_version}}
    end
  end

  defp public(revision) do
    {owner, document} = Map.pop(revision.document, @code_owner_key)

    view = %{
      id: revision.agent_id,
      document: document,
      stream_version: revision.version,
      definition_version: revision.version,
      created_at: revision.inserted_at
    }

    view =
      case owner do
        %{"app" => app, "module" => module} ->
          Map.merge(view, %{code_owner: app, code_module: module})

        nil ->
          view
      end

    view =
      if id = Map.get(revision, :inference_connection_id),
        do: Map.put(view, :inference_connection_id, id),
        else: view

    case revision.restored_from do
      nil -> view
      version -> Map.put(view, :restored_from_definition_version, version)
    end
  end
end
