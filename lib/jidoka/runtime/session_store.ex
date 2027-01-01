defmodule Jidoka.Runtime.SessionStore do
  @moduledoc false

  alias Jido.Persistence.{Config, Store}
  alias Jido.Session
  alias Jido.Thread.Entry
  alias Jidoka.Runtime.Run
  alias Jidoka.Storage

  # Keep the original head key so stored Sessions can be read and upgraded in place.
  @prefix "jidoka:runtime:session:v1:"
  @block_prefix "jidoka:runtime:session:block:v1:"

  def headless_id(agent, turn) do
    "headless_" <>
      Base.url_encode64(:crypto.hash(:sha256, :erlang.term_to_binary({agent, turn})),
        padding: false
      )
  end

  def headless_outcome(agent, turn) do
    headless_request(agent, turn, nil)
  end

  @doc "Checks request identity before a caller can recover a saved result or reservation."
  def headless_request(agent, turn, digest) do
    id = headless_id(agent, turn)

    with {:ok, config} <- Config.open(Storage.checkpoint_adapter()) do
      case read_head(config, id, :run) do
        {:ok, %{agent_id: ^agent, session: %{"metadata" => metadata}}, _token} ->
          recover_outcome(metadata, turn, digest)

        {:pending, %{agent_id: ^agent, turn_id: ^turn, request: _} = pending, token} ->
          resume_request(config, pending, token, digest)

        {:error, _} = error ->
          error

        _ ->
          {:error, :session_not_found}
      end
    end
  end

  @doc "Opens the original Session by its opaque operation ID. Only opt-in requests qualify."
  def operation("headless_" <> suffix = id) when byte_size(suffix) == 43 do
    with true <- String.valid?(suffix) and Regex.match?(~r/\A[A-Za-z0-9_-]+\z/, suffix),
         {:ok, config} <- Config.open(Storage.checkpoint_adapter()) do
      read_operation(config, id)
    else
      false -> {:error, :operation_not_found}
      error -> error
    end
  end

  def operation(_), do: {:error, :operation_not_found}

  defp read_operation(config, id) do
    case read_head(config, id, :run) do
      {:ok, %{agent_id: agent, session: %{"metadata" => metadata}}, _token} ->
        saved_operation(id, agent, metadata)

      {:pending, %{agent_id: agent, turn_id: turn, request: request} = pending, token} ->
        with {:ok, op} <- operation_identity(id, agent, turn, request),
             {:pending, write} <- resume_request(config, pending, token, request["digest"]) do
          {:ok, op, write}
        end

      {:error, :session_not_found} ->
        {:error, :operation_not_found}

      {:error, _} = error ->
        error

      _ ->
        {:error, :operation_not_found}
    end
  end

  defp saved_operation(id, agent, %{
         "jidoka_headless" => %{"turn_id" => turn} = result,
         "jidoka_request" => request
       }) do
    with {:ok, op} <- operation_identity(id, agent, turn, request) do
      status = if result["status"] == "completed", do: :completed, else: :failed
      {:ok, %{op | status: status, result: result}, :saved}
    end
  end

  defp saved_operation(_, _, _), do: {:error, :operation_not_found}

  defp operation_identity(id, agent, turn, %{
         "operation" => %{"definition_id" => definition},
         "definition_version" => version
       }) do
    if headless_id(agent, turn) == id do
      {:ok,
       %{
         id: id,
         agent_id: agent,
         turn_id: turn,
         definition_id: definition,
         definition_version: version,
         status: :unknown,
         waits: [],
         result: nil
       }}
    else
      {:error, :operation_not_found}
    end
  end

  defp operation_identity(_, _, _, _), do: {:error, :operation_not_found}

  defp recover_outcome(metadata, turn, digest) do
    with %{"turn_id" => ^turn} = result <- metadata["jidoka_headless"],
         :ok <- match_request(metadata["jidoka_request"], digest) do
      {:ok, result}
    else
      {:error, _} = error -> error
      _ -> {:error, :session_not_found}
    end
  end

  defp match_request(_, nil), do: :ok
  defp match_request(nil, {:legacy, _}), do: :ok

  defp match_request(request, {:legacy, signal}) do
    with {:ok, digest} <- Run.digest(signal), do: match_request(request, digest)
  end

  defp match_request(%{"digest" => digest}, digest), do: :ok
  defp match_request(nil, _), do: {:error, :unverified_turn}
  defp match_request(_, _), do: {:error, :turn_conflict}

  @doc """
  Reserves the Session head for one request, Agent revision and account.
  The final append replaces the head in the transaction that saves the block and index.
  """
  def reserve_run(%{condition: :not_found} = write, turn, digest, version, connection \\ nil) do
    request = %{"digest" => digest, "definition_version" => version, "phase" => "reserved"}
    request = if connection, do: Map.put(request, "connection", connection), else: request

    request =
      if write[:operation], do: Map.put(request, "operation", write.operation), else: request

    save_pending(write, turn, request)
  end

  @doc """
  Grants one caller permission to submit a reserved Turn.
  A record without a phase can already be in flight. Never submit it again.
  """
  def begin_submission(%{request: %{"phase" => "reserved"} = request} = write, turn) do
    save_pending(write, turn, Map.delete(request, "phase"))
  end

  defp save_pending(write, turn, request) do
    id = write.base.id
    pending = %{pending_session: id, agent_id: write.agent_id, turn_id: turn, request: request}

    with {:ok, bytes} <- Config.encode(write.config, pending),
         :ok <- commit(write, id, bytes, []),
         {:pending, ^pending, token} <- read_head(write.config, id, :run) do
      {:ok, Map.put(%{write | condition: token}, :request, request)}
    else
      {:error, :session_conflict} -> {:error, :busy}
      {:error, _} = error -> error
      _ -> {:error, {:turn_outcome_unknown, turn}}
    end
  end

  def list_headless(agent, opts) when is_binary(agent) and byte_size(agent) in 1..255 do
    prefix = headless_prefix(agent)
    limit = Keyword.get(opts, :limit, 20)
    cursor = Keyword.get(opts, :after)

    with true <- is_integer(limit) and limit in 1..100,
         true <- is_nil(cursor) or (is_binary(cursor) and String.starts_with?(cursor, prefix)),
         {:ok, config} <- Config.open(Storage.checkpoint_adapter()),
         {:ok, page, next} <- Storage.checkpoint_page(prefix, cursor, limit),
         {:ok, rows} <- decode_page(config, agent, page, []) do
      {:ok, %{sessions: rows, next: next}}
    else
      false -> {:error, :invalid_session_page}
      {:error, _reason} = error -> error
    end
  end

  def list_headless(_agent, _opts), do: {:error, :invalid_agent_id}

  defp decode_page(_, _, [], acc), do: {:ok, Enum.reverse(acc)}

  defp decode_page(config, agent, [{key, bytes} | rest], acc) do
    with {:ok, %{id: id, agent_id: ^agent, turn_id: turn, status: status, updated_at: time} = row}
         when is_binary(turn) and byte_size(turn) in 1..255 and is_binary(status) and
                status != "" and is_integer(time) and time >= 0 <- Config.decode(config, bytes),
         true <- id == headless_id(agent, turn) and key == index_key(agent, id, time) do
      decode_page(config, agent, rest, [row | acc])
    else
      _ -> {:error, :invalid_run_history}
    end
  end

  def subscribe_headless(agent) when is_binary(agent) and byte_size(agent) in 1..255,
    do: Phoenix.PubSub.subscribe(Jidoka.PubSub, headless_topic(agent))

  def subscribe_headless(_agent), do: {:error, :invalid_agent_id}

  @doc "Subscribes the caller to each change of this Agent's tracked operations."
  def subscribe_work(agent) when is_binary(agent) and byte_size(agent) in 1..255,
    do: Phoenix.PubSub.subscribe(Jidoka.PubSub, work_topic(agent))

  def subscribe_work(_agent), do: {:error, :invalid_agent_id}

  @doc "Removes the caller's subscription to this Agent's tracked operations."
  def unsubscribe_work(agent) when is_binary(agent),
    do: Phoenix.PubSub.unsubscribe(Jidoka.PubSub, work_topic(agent))

  @doc "Tells subscribers that an operation now waits, or has an outcome."
  def notify_work(agent, turn) do
    Phoenix.PubSub.local_broadcast(
      Jidoka.PubSub,
      work_topic(agent),
      {:jidoka, :agent_work_changed, agent, headless_id(agent, turn)}
    )
  end

  defp work_topic(agent), do: "agent_work:" <> agent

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
    with {:ok, head, session} <- trace_session(agent_id, id) do
      {:ok,
       %{
         id: session.id,
         agent_id: head.agent_id,
         status: session.status,
         thread_id: session.thread.id,
         room_id: session.metadata["chat_room_id"],
         previous_id: session.metadata["previous_session_id"],
         updated_at: session.updated_at,
         checkpoint_head_bytes: head.bytes,
         entries: Enum.map(session.thread.entries, &trace_entry/1)
       }}
    end
  end

  def trace(_agent_id, _id), do: {:error, :invalid_session_id}

  @doc false
  def trace_payload(agent_id, id, entry_id) do
    with {:ok, _head, session} <- trace_session(agent_id, id),
         %Entry{payload: payload} <-
           Enum.find(session.thread.entries, &(&1.id == entry_id)) do
      {:ok, payload}
    else
      nil -> {:error, :trace_payload_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp trace_session(agent_id, id) when is_binary(id) and byte_size(id) in 1..255 do
    with {:ok, config} <- Config.open(Storage.checkpoint_adapter()),
         {:ok, %{agent_id: owner} = head, _condition} <- read_head(config, id),
         true <- is_nil(agent_id) or agent_id == owner,
         {:ok, session} <- restore(config, id, head) do
      {:ok, head, session}
    else
      false -> {:error, :session_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp trace_session(_agent_id, _id), do: {:error, :invalid_session_id}

  defp trace_entry(entry) do
    payload = entry.payload
    outcome = payload["outcome"] || %{}

    %{
      id: entry.id,
      seq: entry.seq,
      at: entry.at,
      kind: to_string(entry.kind),
      turn_id: history_turn_id(entry),
      name: trace_identifier(payload["tool_name"] || payload["model"] || payload["role"]),
      status: trace_identifier(payload["status"]),
      duration_ms: trace_duration(payload["outcome"] || payload),
      details: trace_details(entry.kind, payload, outcome)
    }
  end

  defp trace_details(:ai_model_attempt, payload, outcome) do
    %{
      request_id: trace_identifier(payload["req_llm_request_id"]),
      model_attempt_id: trace_identifier(payload["model_attempt_id"]),
      call: trace_number(payload["model_call"]),
      attempt: trace_number(payload["model_attempt"]),
      started_at_ms: trace_number(outcome["started_at_ms"]),
      finish_reason: trace_identifier(outcome["finish_reason"]),
      category: trace_identifier(outcome["category"]),
      retryable: trace_flag(outcome["retryable"]),
      accepted_output: trace_flag(payload["output_allowed"]),
      usage_available: usage_available(outcome),
      input_tokens: trace_number(get_in(outcome, ["usage", "input_tokens"])),
      output_tokens: trace_number(get_in(outcome, ["usage", "output_tokens"])),
      total_tokens: trace_number(get_in(outcome, ["usage", "total_tokens"]))
    }
  end

  defp trace_details(:ai_tool_attempt, payload, _outcome) do
    %{
      call_id: trace_identifier(payload["tool_call_id"]),
      round: trace_number(payload["tool_round"]),
      started_at_ms: trace_number(payload["started_at_ms"]),
      effects: trace_number(payload["effects_count"]),
      lua_operations: lua_operations(payload["output"]),
      review: trace_identifier(get_in(payload, ["review", "status"]))
    }
  end

  defp trace_details(:ai_request_outcome, payload, _outcome) do
    %{
      reason_code: trace_identifier(payload["reason_code"]),
      model_calls: trace_number(payload["model_calls"]),
      action_calls: trace_number(payload["tool_calls"]),
      action_errors: trace_number(payload["tool_errors"]),
      tool_cycles: trace_number(payload["tool_cycles"]),
      retries: trace_number(payload["retries"]),
      total_tokens: trace_number(get_in(payload, ["usage", "total_tokens"]))
    }
  end

  defp trace_details(_kind, _payload, _outcome), do: %{}

  # Jido can normalize missing usage to zero on an error. Numeric zero alone
  # cannot distinguish an old normalized record from a provider measurement.
  defp usage_available(%{"usage_available" => flag}) when is_boolean(flag), do: flag

  defp usage_available(%{"usage" => usage}) when is_map(usage) do
    if Enum.any?(~w(input_tokens output_tokens total_tokens), fn key ->
         is_integer(usage[key]) and usage[key] > 0
       end),
       do: true
  end

  defp usage_available(_), do: nil

  defp lua_operations(%{"lua_calls" => calls}) when is_list(calls) do
    Enum.map_join(calls, ", ", fn
      %{"name" => name, "status" => status} -> "#{name} (#{status})"
      _invalid -> ""
    end)
  end

  defp lua_operations(_calls), do: nil

  defp trace_identifier(value) when is_binary(value) and byte_size(value) <= 255, do: value

  defp trace_identifier(value) when is_atom(value) and not is_nil(value),
    do: Atom.to_string(value)

  defp trace_identifier(_value), do: nil

  defp trace_number(value) when is_integer(value) and value >= 0, do: value
  defp trace_number(_value), do: nil

  defp trace_flag(value) when is_boolean(value), do: if(value, do: "Yes", else: "No")
  defp trace_flag(_value), do: nil

  defp trace_duration(%{"duration_ms" => duration}) when is_integer(duration), do: duration

  defp trace_duration(%{"started_at_ms" => start, "completed_at_ms" => finish})
       when is_integer(start) and is_integer(finish) and finish >= start,
       do: finish - start

  defp trace_duration(_payload), do: nil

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

  # Read the exact committed block. Older checkpoints can have several Turns
  # together in a single block, so use the entry references when restoring them.
  def history_entries(%{agent_id: agent_id, session_id: id, id: turn_id}, trigger_text) do
    with {:ok, config} <- Config.open(Storage.checkpoint_adapter()),
         {:ok, %{agent_id: ^agent_id} = head, _condition} <- read_head(config, id),
         {:ok, entries} <- history_block(config, id, turn_id, head),
         entries when entries != [] <- Enum.filter(entries, &(history_turn_id(&1) == turn_id)) do
      {:ok, Enum.flat_map(entries, &history_content(&1, trigger_text))}
    else
      _unavailable -> {:error, :history_unavailable}
    end
  end

  defp history_block(config, id, turn_id, head) do
    case Store.read(config.store, block_key(id, turn_id)) do
      {:ok, bytes, _condition} ->
        with {:ok, %{entries: entries}} when is_list(entries) <- Config.decode(config, bytes) do
          Enum.reduce_while(entries, {:ok, []}, &decode_history_entry/2)
        end

      {:error, :not_found} ->
        with {:ok, session} <- restore(config, id, head), do: {:ok, session.thread.entries}

      {:error, _reason} = error ->
        error
    end
  end

  defp decode_history_entry(encoded, {:ok, entries}) do
    case Entry.decode(encoded) do
      {:ok, entry} -> {:cont, {:ok, [entry | entries]}}
      error -> {:halt, error}
    end
  end

  defp history_turn_id(%Entry{refs: refs}),
    do: refs[:request_id] || refs["request_id"] || refs[:turn_id] || refs["turn_id"]

  defp history_content(%Entry{kind: kind, payload: %{"role" => "user"}} = entry, trigger_text)
       when kind in [:ai_message, :message] do
    history_row(entry, "message", "user", trigger_text)
  end

  defp history_content(
         %Entry{kind: :ai_message, payload: %{"role" => "assistant", "content" => content}} =
           entry,
         _trigger_text
       ) do
    history_row(entry, "message", "assistant", history_text(content))
  end

  defp history_content(
         %Entry{kind: :message, payload: %{"role" => "assistant", "text" => text}} = entry,
         _trigger_text
       ) do
    history_row(entry, "message", "assistant", text)
  end

  defp history_content(
         %Entry{kind: :ai_tool_attempt, payload: %{"tool_name" => name} = payload} = entry,
         _trigger_text
       )
       when is_binary(name) do
    body =
      case payload["output"] do
        %{"text" => text} when is_binary(text) -> text
        output when is_binary(output) -> output
        output when is_map(output) or is_list(output) -> JSON.encode!(output)
        _other -> get_in(payload, ["error", "message"])
      end

    history_row(entry, "tool_result", name, body)
  end

  defp history_content(_entry, _trigger_text), do: []

  defp history_text(parts) when is_list(parts) do
    for(%{"type" => "text", "text" => text} <- parts, is_binary(text), do: text)
    |> Enum.join("\n")
  end

  defp history_text(text), do: text

  defp history_row(entry, kind, name, body) when is_binary(body) and body != "" do
    if String.valid?(body) do
      [
        %{
          entry_id: entry.id,
          sequence: entry.seq,
          at: entry.at,
          kind: kind,
          name: name,
          body: String.replace(body, <<0>>, "")
        }
      ]
    else
      []
    end
  end

  defp history_row(_entry, _kind, _name, _body), do: []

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
        check_session(head, session, condition)

      {:ok, _head, _condition} ->
        {:error, :session_agent_mismatch}

      {:error, :session_not_found} ->
        # No committed digest can vouch for the caller's seed entries.
        with {:ok, _} <- Session.decode(session), do: {:ok, nil, :not_found}

      {:error, _reason} = error ->
        error
    end
  end

  defp check_session(head, session, condition) do
    if matches?(head, session) do
      {:ok, Map.get(head, :last), condition}
    else
      with {:ok, _} <- Session.decode(session), do: {:error, :session_conflict}
    end
  end

  defp matches?(%{legacy: true, session: document}, session),
    do: match?({:ok, ^session}, Session.decode(document))

  # Compare caller-supplied history without reading the saved blocks.
  defp matches?(head, session),
    do: head.session === session_header(session) and head.history_hash == history_hash(session)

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
           }),
         {:ok, index} <- headless_index(write, session) do
      case commit(write, session.id, head, [{key, :not_found, block} | index]) do
        :ok when is_map_key(write, :defer_notification) -> :ok
        :ok -> notify_headless(write.agent_id, session.metadata["jidoka_headless"])
        {:error, :session_conflict} -> resolve_retry(write.config, key, block)
        result -> result
      end
    end
  end

  defp headless_index(write, session) do
    case session.metadata["jidoka_headless"] do
      %{"turn_id" => turn, "status" => status} ->
        row = %{
          id: session.id,
          agent_id: write.agent_id,
          turn_id: turn,
          status: status,
          updated_at: session.updated_at
        }

        key = index_key(write.agent_id, session.id, session.updated_at)

        with {:ok, bytes} <- Config.encode(write.config, row),
             do: {:ok, [{key, :not_found, bytes}]}

      _other ->
        {:ok, []}
    end
  end

  defp headless_prefix(agent), do: "jidoka:runtime:headless:v1:" <> key_part(agent) <> ":"

  defp index_key(agent, id, time) do
    order = Integer.to_string(9_999_999_999_999 - time) |> String.pad_leading(13, "0")
    headless_prefix(agent) <> order <> ":" <> id
  end

  defp headless_topic(agent), do: "agent_runs:" <> agent

  @doc "Notifies subscribers after the Session and its work index have committed."
  def notify_headless(agent, %{"turn_id" => turn, "status" => _status}) do
    notify_work(agent, turn)

    Phoenix.PubSub.local_broadcast(
      Jidoka.PubSub,
      headless_topic(agent),
      {:jidoka, :agent_run_saved, agent, turn}
    )
  end

  def notify_headless(_agent, _metadata), do: :ok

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

  defp read_head(config, id, mode \\ :session) do
    case Store.read(config.store, @prefix <> id) do
      {:ok, bytes, condition} ->
        decode_head(config, id, mode, bytes, condition)

      {:error, :not_found} ->
        {:error, :session_not_found}

      {:error, reason} ->
        {:error, {:session_read_failed, reason}}
    end
  end

  defp decode_head(config, id, mode, bytes, condition) do
    case Config.decode(config, bytes) do
      {:ok, %{pending_session: ^id} = pending} when mode == :run ->
        {:pending, pending, condition}

      {:ok, %{pending_session: ^id}} ->
        {:error, :session_not_found}

      {:ok, %{agent_id: agent_id, session: %{"id" => ^id}, last: _, history_hash: hash} = head}
      when is_binary(agent_id) and is_binary(hash) and byte_size(hash) == 32 ->
        {:ok, Map.put(head, :bytes, byte_size(bytes)), condition}

      {:ok, %{"agent_id" => agent_id, "session" => %{"id" => ^id} = session}}
      when is_binary(agent_id) ->
        {:ok, %{agent_id: agent_id, session: session, legacy: true, bytes: byte_size(bytes)},
         condition}

      _invalid ->
        {:error, :invalid_saved_session}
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

  defp resume_request(config, pending, token, digest) do
    %{agent_id: agent, turn_id: turn, request: request} = pending

    with :ok <- match_request(request, digest) do
      if is_binary(digest) do
        {:pending,
         %{
           config: config,
           agent_id: agent,
           base: Session.new(id: pending.pending_session),
           condition: token,
           previous: nil,
           request: request
         }}
      else
        {:error, {:turn_outcome_unknown, turn}}
      end
    end
  end
end
