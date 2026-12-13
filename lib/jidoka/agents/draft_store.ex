defmodule Jidoka.Agents.DraftStore do
  @moduledoc false
  import Ecto.Query

  alias Jidoka.Agents.{Definition, Draft, Store}
  alias Jidoka.Storage

  @doc "Stores an Agent draft or revision proposal for the owner in the given Chat."
  def insert(owner, room, document, proposal \\ nil) do
    %Draft{
      id: Ecto.UUID.generate(),
      owner_id: owner,
      room_id: room,
      document: document,
      proposal: proposal
    }
    |> Storage.repo().insert()
    |> result()
  end

  @doc "Lists recent drafts and revision proposals for the owner in the given Chat."
  def list(owner, room) do
    query = from d in drafts(owner, room), order_by: [desc: d.inserted_at, asc: d.id], limit: 10
    {:ok, Enum.map(Storage.repo().all(query), &view/1)}
  end

  @doc "Updates a pending Agent draft when its review version matches."
  def update(owner, room, id, version, document)
      when is_binary(id) and is_integer(version) and version > 0 do
    repo = Storage.repo()
    query = from d in pending(owner, room, id, version), where: is_nil(d.proposal)

    with %Draft{document: current} <- repo.one(query),
         document = Map.merge(Map.take(current, ["schedules"]), document),
         {1, _} <- repo.update_all(query, set: [document: document], inc: [version: 1]) do
      result(read(owner, room, id))
    else
      _stale -> {:error, :draft_conflict}
    end
  end

  def update(_owner, _room, _id, _version, _document), do: {:error, :invalid_input}

  @doc "Reads the Agent ID and proposal for a pending revision at the given review version."
  def revision_proposal(owner, room, id, version) do
    case read(owner, room, id) do
      {:ok, %Draft{version: ^version, approved: false, proposal: %{} = proposal} = draft} ->
        {:ok, draft.document["id"], proposal}

      _unavailable ->
        {:error, :draft_conflict}
    end
  end

  @doc "Updates a pending proposal for review against a newer Agent revision."
  def rebase(owner, room, id, version, document, proposal) do
    query = from d in pending(owner, room, id, version), where: not is_nil(d.proposal)

    case Storage.repo().update_all(query,
           set: [document: document, proposal: proposal],
           inc: [version: 1]
         ) do
      {1, _} -> result(read(owner, room, id))
      {0, _} -> {:error, :draft_conflict}
    end
  end

  @doc "Saves the reviewed Agent revision and records the approval in one transaction."
  def approve(owner, room, id, version)
      when is_binary(id) and is_integer(version) and version > 0 do
    repo = Storage.repo()

    repo.transact(fn ->
      query = pending(owner, room, id, version)
      {updated, _} = repo.update_all(query, set: [approved: true])

      case {updated, read(owner, room, id)} do
        {1, {:ok, draft}} ->
          save(draft)

        {0, {:ok, %Draft{version: ^version, approved: true} = draft}} ->
          Store.revision(draft.document["id"], approved_revision(draft.proposal))

        _other ->
          {:error, :draft_conflict}
      end
    end)
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :agent_storage_error}
  end

  def approve(_owner, _room, _id, _version), do: {:error, :invalid_input}

  defp save(%Draft{document: document, proposal: nil}), do: Store.create_new(document)

  defp save(%Draft{document: document, proposal: %{"base" => base}}),
    do: Store.approve_change(document["id"], document, base)

  defp approved_revision(nil), do: 1
  defp approved_revision(%{"base" => base}), do: base + 1

  defp drafts(owner, room),
    do: from(d in Draft, where: d.owner_id == ^owner and d.room_id == ^room)

  defp pending(owner, room, id, version) do
    from(d in drafts(owner, room),
      where: d.id == ^id and d.version == ^version and not d.approved
    )
  end

  defp read(owner, room, id) do
    case Storage.repo().one(from(d in drafts(owner, room), where: d.id == ^id)) do
      %Draft{} = draft -> {:ok, draft}
      nil -> {:error, :draft_not_found}
    end
  end

  defp result({:ok, draft}), do: {:ok, view(draft)}
  defp result({:error, _reason}), do: {:error, :agent_storage_error}

  defp view(draft) do
    [plugin] = get_in(draft.document, ["definition", "definition", "plugins"])
    %{"instructions" => prompt, "model" => model} = Definition.plugin_config(plugin)

    draft
    |> Map.take([:id, :version, :document, :approved, :proposal])
    |> Map.merge(%{
      prompt: prompt,
      model: model,
      approved_revision: if(draft.approved, do: approved_revision(draft.proposal))
    })
  end
end
