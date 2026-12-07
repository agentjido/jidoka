defmodule Jidoka.Chat.TurnHistory do
  @moduledoc false

  import Ecto.Query, except: [update: 2]

  alias Jidoka.Chat.{Attachments, History, Rooms}
  alias Jidoka.Storage

  @queue "jidoka_chat_reply_work"
  @invalid {:error, :invalid_turn_history_query}
  @max_position 2_147_483_647

  @doc "Searches the entries visible to a room principal."
  def search(caller, room_id, input) when is_map(input) do
    terms = input["terms"]
    limit = Map.get(input, "limit", 5)
    offset = Map.get(input, "offset", 0)

    with true <- identifier?(terms, 160),
         terms when terms != "" <- String.trim(terms),
         true <- limit in 1..10 and offset in 0..@max_position,
         {:ok, scope} <- authorize(caller, room_id, input["agent_id"]) do
      Storage.search_turn_history(scope, %{terms: terms, limit: limit, offset: offset})
    else
      {:error, _reason} = error -> error
      _invalid -> @invalid
    end
  end

  def search(_caller, _room_id, _input), do: @invalid

  @doc "Returns a page of Session entries visible to a room principal."
  def read(caller, room_id, input) when is_map(input) do
    session_id = input["session_id"]
    limit = Map.get(input, "limit", 5)
    sequence = Map.get(input, "from_sequence", 0)
    text_offset = Map.get(input, "text_offset", 0)

    with true <- identifier?(session_id, 255),
         true <-
           limit in 1..10 and sequence in 0..@max_position and text_offset in 0..@max_position,
         {:ok, scope} <- authorize(caller, room_id, input["agent_id"]) do
      Storage.read_turn_history(scope, %{
        session_id: session_id,
        limit: limit,
        from_sequence: sequence,
        text_offset: text_offset
      })
    else
      {:error, _reason} = error -> error
      _invalid -> @invalid
    end
  end

  def read(_caller, _room_id, _input), do: @invalid

  @doc "Lists completed Turns that are due for indexing."
  def pending(now, limit) do
    query =
      from work in eligible(),
        where: work.history_pending_at <= ^now,
        order_by: [work.history_pending_at, work.id],
        limit: ^limit,
        select: %{
          id: work.id,
          room_id: work.room_id,
          agent_id: work.agent_id,
          session_id: work.session_id,
          trigger_id: work.trigger_id,
          pending_at: work.history_pending_at
        }

    {:ok, Storage.repo().all(query, log: false)}
  rescue
    _error in [DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :history_unavailable}
  end

  @doc "Reads the visible text of the user message that started the Turn."
  def trigger_text(%{room_id: room, trigger_id: trigger}) do
    with {:ok, message} <- History.read(room, nil, {:message, trigger}),
         do: {:ok, Attachments.text(message)}
  end

  @doc "Updates work if the due time still matches the selected row."
  def update_pending(%{id: id, pending_at: previous}, next) do
    update(
      from(work in @queue, where: work.id == ^id and work.history_pending_at == ^previous),
      next
    )
  end

  @doc "Queues eligible Turns after the local history index is lost."
  def requeue do
    update(from(work in eligible(), where: is_nil(work.history_pending_at)), 0)
  end

  defp eligible do
    from work in @queue,
      where: work.status == "done" and is_nil(work.failure) and not is_nil(work.session_id)
  end

  defp update(query, next) do
    Storage.repo().update_all(query, [set: [history_pending_at: next]], log: false)
    :ok
  rescue
    _error in [DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :history_unavailable}
  end

  defp authorize(caller, room_id, agent_id) do
    with true <- identifier?(room_id, 255),
         true <- is_nil(agent_id) or identifier?(agent_id, 64),
         {:ok, key} <- Rooms.principal(caller),
         {:ok, room} <- Rooms.get(room_id, key) do
      scope(Rooms.identity(key), room, agent_id)
    else
      false -> @invalid
      {:error, :invalid_chat_principal} -> {:error, :forbidden}
      {:error, _reason} = error -> error
    end
  end

  defp scope({:human, id}, %{id: room, owner_user_id: id}, agent_id),
    do: {:ok, %{room_id: room, agent_id: agent_id}}

  defp scope({:agent, id}, %{id: room}, agent_id) when agent_id in [id, nil],
    do: {:ok, %{room_id: room, agent_id: id}}

  defp scope(_principal, _room, _agent_id), do: {:error, :forbidden}

  defp identifier?(value, max) do
    is_binary(value) and byte_size(value) in 1..max and String.valid?(value) and
      not String.contains?(value, <<0>>)
  end
end
