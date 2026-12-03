defmodule Jidoka.Runtime.SessionStore do
  @moduledoc false

  alias Jido.Persistence.{Config, Store}
  alias Jido.Session
  alias Jido.Thread.Entry
  alias Jidoka.Storage

  # Keep the original head key so stored Sessions can be read and upgraded in place.
  @prefix "jidoka:runtime:session:v1:"
  @block_prefix "jidoka:runtime:session:block:v1:"

  @doc "Gets a saved Runtime Session."
  def get(id) when is_binary(id) and byte_size(id) > 0 do
    with {:ok, config} <- Config.open(Storage.checkpoint_adapter()),
         {:ok, head, _condition} <- read_head(config, id) do
      restore(config, id, head)
    end
  end

  def get(_id), do: {:error, :invalid_session_id}

  @doc "Projects trace metadata for a session owned by the specified Agent."
  def trace(agent_id, id) when is_binary(id) and byte_size(id) in 1..255 do
    with {:ok, config} <- Config.open(Storage.checkpoint_adapter()),
         {:ok, %{agent_id: ^agent_id} = head, _condition} <- read_head(config, id),
         {:ok, session} <- restore(config, id, head) do
      {:ok,
       %{
         id: session.id,
         status: session.status,
         thread_id: session.thread.id,
         room_id: session.metadata["chat_room_id"],
         previous_id: session.metadata["previous_session_id"],
         updated_at: session.updated_at,
         entries: Enum.map(session.thread.entries, &trace_entry/1)
       }}
    else
      {:ok, _other_session, _condition} -> {:error, :session_not_found}
      {:error, _reason} = error -> error
    end
  end

  def trace(_agent_id, _id), do: {:error, :invalid_session_id}

  defp trace_entry(entry) do
    %{
      id: entry.id,
      seq: entry.seq,
      at: entry.at,
      kind: to_string(entry.kind),
      turn_id: entry.refs[:request_id] || entry.refs["request_id"] || entry.refs["turn_id"],
      name: entry.payload["tool_name"] || entry.payload["model"] || entry.payload["role"],
      status: entry.payload["status"],
      duration_ms: entry.payload["duration_ms"]
    }
  end

  @doc "Gets the Lua calls recorded for the selected Turn."
  def lua_calls(nil, _turn_id), do: {:ok, []}

  def lua_calls(id, turn_id) do
    with {:ok, config} <- Config.open(Storage.checkpoint_adapter()),
         {:ok, bytes, _condition} <- Store.read(config.store, block_key(id, turn_id)),
         {:ok, %{entries: entries}} when is_list(entries) <- Config.decode(config, bytes) do
      calls =
        for %{
              "kind" => %{"type" => "atom", "value" => "ai_tool_attempt"},
              "refs" => refs,
              "payload" => %{"tool_name" => "run_lua", "tool_call_id" => call_id} = attempt
            } <- entries,
            Map.get(refs, :request_id, refs["request_id"]) == turn_id,
            is_binary(call_id) do
          %{
            id: call_id,
            status: if(attempt["status"] == "ok", do: :ok, else: :error),
            script: trace_text(get_in(attempt, ["input", "script"])),
            output: trace_text(get_in(attempt, ["output", "text"])),
            error: trace_text(get_in(attempt, ["error", "message"])),
            duration_ms: attempt["duration_ms"]
          }
        end

      {:ok, calls}
    else
      {:error, :not_found} -> {:ok, []}
      _error -> {:error, :lua_calls_unavailable}
    end
  end

  defp trace_text(text) when is_binary(text), do: String.byte_slice(text, 0, 4_096)
  defp trace_text(_value), do: nil

  @doc "Opens a Runtime Session and prepares its state."
  def prepare(agent_id, %Session{id: id} = session, turn_id \\ nil) do
    with {:ok, config} <- Config.open(Storage.checkpoint_adapter()),
         {:ok, previous, condition} <- expected_head(config, agent_id, session),
         :ok <- check_turn_id(config, id, turn_id) do
      {:ok,
       %{
         config: config,
         agent_id: agent_id,
         base: session,
         previous: previous,
         condition: condition
       }}
    end
  end

  @doc "Appends entries to a Runtime Session."
  def append(write, turn_id, %Session{} = session) when is_binary(turn_id) and turn_id != "" do
    {prefix, added} = Enum.split(session.thread.entries, write.base.thread.rev)

    if prefix == write.base.thread.entries and added != [] and session.id == write.base.id do
      entries = if write.previous, do: added, else: session.thread.entries
      commit_block(write, turn_id, session, entries)
    else
      {:error, :invalid_session_append}
    end
  end

  @doc "Closes the selected Runtime Session."
  def close(write) do
    session = Session.close(write.base)

    if is_nil(write.previous) and session.thread.rev > 0 do
      commit_block(write, :seed, session, session.thread.entries)
    else
      with {:ok, head} <- encode_head(write, session, write.previous) do
        commit(write, session.id, head, [])
      end
    end
  end

  defp expected_head(config, agent_id, session) do
    case read_head(config, session.id) do
      {:ok, %{agent_id: ^agent_id, session: %{"status" => "closed"}}, _condition} ->
        {:error, :session_closed}

      {:ok, %{agent_id: ^agent_id} = head, condition} ->
        if matches?(head, session),
          do: {:ok, Map.get(head, :last), condition},
          else: {:error, :session_conflict}

      {:ok, _head, _condition} ->
        {:error, :session_agent_mismatch}

      {:error, :session_not_found} ->
        {:ok, nil, :not_found}

      {:error, _reason} = error ->
        error
    end
  end

  defp matches?(%{legacy: true, session: document}, session),
    do: match?({:ok, ^session}, Session.decode(document))

  # Compare caller-supplied history without reading the saved blocks.
  defp matches?(head, session),
    do: head.session == session_header(session) and head.history_hash == history_hash(session)

  defp check_turn_id(_config, _id, nil), do: :ok

  defp check_turn_id(config, id, turn_id) do
    case Store.read(config.store, block_key(id, turn_id)) do
      {:error, :not_found} -> :ok
      {:ok, _bytes, _condition} -> {:error, :session_turn_conflict}
      {:error, reason} -> {:error, {:session_read_failed, reason}}
    end
  end

  defp commit_block(write, turn_id, session, entries) do
    key = block_key(session.id, turn_id)

    with {:ok, head} <- encode_head(write, session, turn_id),
         {:ok, block} <-
           Config.encode(write.config, %{
             previous: write.previous,
             entries: Enum.map(entries, &Entry.encode/1),
             head_hash: :crypto.hash(:sha256, head)
           }) do
      case commit(write, session.id, head, [{key, :not_found, block}]) do
        {:error, :session_conflict} -> resolve_retry(write.config, key, block)
        result -> result
      end
    end
  end

  defp resolve_retry(config, key, block) do
    case Store.read(config.store, key) do
      {:ok, ^block, _condition} -> :ok
      {:ok, _other, _condition} -> {:error, :session_turn_conflict}
      {:error, :not_found} -> {:error, :session_conflict}
      {:error, reason} -> {:error, {:session_read_failed, reason}}
    end
  end

  defp commit(write, id, head, blocks) do
    writes = blocks ++ [{@prefix <> id, write.condition, head}]

    case Storage.compare_and_swap_checkpoints(write.config.store, writes) do
      :ok -> :ok
      {:error, :conflict} -> {:error, :session_conflict}
      {:error, reason} -> {:error, {:session_write_failed, id, reason}}
    end
  end

  defp encode_head(write, session, last) do
    Config.encode(write.config, %{
      agent_id: write.agent_id,
      session: session_header(session),
      history_hash: history_hash(session),
      last: last
    })
  end

  defp session_header(session) do
    thread = %{session.thread | entries: [], rev: 0, stats: %{entry_count: 0}}
    document = Session.encode(%{session | thread: thread})
    put_in(document, ["thread", "rev"], session.thread.rev)
  end

  defp history_hash(session) do
    :crypto.hash(:sha256, :erlang.term_to_iovec(session.thread.entries, [:deterministic]))
  end

  defp read_head(config, id) do
    case Store.read(config.store, @prefix <> id) do
      {:ok, bytes, condition} ->
        case Config.decode(config, bytes) do
          {:ok,
           %{agent_id: agent_id, session: %{"id" => ^id}, last: _, history_hash: hash} = head}
          when is_binary(agent_id) and is_binary(hash) and byte_size(hash) == 32 ->
            {:ok, head, condition}

          {:ok, %{"agent_id" => agent_id, "session" => %{"id" => ^id} = session}}
          when is_binary(agent_id) ->
            {:ok, %{agent_id: agent_id, session: session, legacy: true}, condition}

          _invalid ->
            {:error, :invalid_saved_session}
        end

      {:error, :not_found} ->
        {:error, :session_not_found}

      {:error, reason} ->
        {:error, {:session_read_failed, reason}}
    end
  end

  defp restore(_config, _id, %{legacy: true, session: document}), do: decode_session(document)

  defp restore(config, id, head) do
    with %{"thread" => %{"rev" => rev}} when is_integer(rev) and rev >= 0 <- head.session,
         {:ok, entries} <- read_entries(config, id, head.last, rev, []),
         document = put_in(head.session, ["thread", "entries"], entries),
         {:ok, session} <- decode_session(document),
         true <- history_hash(session) == head.history_hash do
      {:ok, session}
    else
      {:error, _reason} = error -> error
      _invalid -> {:error, :invalid_saved_session}
    end
  end

  defp read_entries(_config, _id, nil, 0, entries), do: {:ok, entries}

  defp read_entries(config, id, last, remaining, acc)
       when (is_binary(last) or last == :seed) and remaining > 0 do
    case Store.read(config.store, block_key(id, last)) do
      {:ok, bytes, _condition} ->
        with {:ok, %{previous: previous, entries: entries}}
             when is_list(entries) and entries != [] <-
               Config.decode(config, bytes),
             false <- List.improper?(entries),
             count when count <= remaining <- length(entries) do
          read_entries(config, id, previous, remaining - count, entries ++ acc)
        else
          _invalid -> {:error, :invalid_saved_session}
        end

      {:error, :not_found} ->
        {:error, :invalid_saved_session}

      {:error, reason} ->
        {:error, {:session_read_failed, reason}}
    end
  end

  defp read_entries(_config, _id, _last, _remaining, _acc), do: {:error, :invalid_saved_session}

  defp decode_session(document) do
    case Session.decode(document) do
      {:ok, session} -> {:ok, session}
      {:error, _reason} -> {:error, :invalid_saved_session}
    end
  end

  defp block_key(id, :seed), do: @block_prefix <> key_part(id) <> ":seed"
  defp block_key(id, turn_id), do: @block_prefix <> key_part(id) <> ":turn:" <> key_part(turn_id)
  defp key_part(id), do: Base.url_encode64(id, padding: false)
end
