defmodule Jidoka.Runtime.Store do
  @moduledoc false

  require Ash.Query

  alias Jidoka.Agents
  alias Jidoka.Runtime.Conversation
  alias Jidoka.Runtime.Ingress.{Domain, Inbox, Item, Transaction, View}
  alias Jidoka.Runtime.Sessions.Session

  @options [domain: Domain, authorize?: false]
  @storage Application.compile_env!(:jidoka, :storage)
  @lock if(@storage.target == :server, do: [lock: "FOR UPDATE"], else: [])
  @not_found [not_found_error?: false]
  @session_source "/jidoka/runtime/sessions/"
  @request_type "jido.ai.request"
  @attempt_limit 5

  def find_binding(agent_id), do: inbox(agent_id, [])

  def get_inbox(agent_id) when is_binary(agent_id) do
    with {:ok, inbox} <- existing_or_new_inbox(agent_id), do: {:ok, View.inbox(inbox)}
  end

  def get_inbox(_agent_id), do: {:error, :inbox_not_found}

  def ensure_inbox(agent_id) do
    case inbox(agent_id, []) do
      {:ok, nil} ->
        Inbox
        |> Ash.Changeset.for_create(:create, %{agent_id: agent_id})
        |> Ash.create(
          @options ++
            [
              upsert?: true,
              upsert_fields: [],
              return_skipped_upsert?: true,
              touch_update_defaults?: false
            ]
        )
        |> normalize()

      result ->
        result
    end
  end

  def reserve(agent_id, version) do
    transaction(fn ->
      with {:ok, inbox} <- ensure_locked(agent_id), do: pin(inbox, version)
    end)
  end

  def update_binding(agent_id, expected, attrs) do
    transaction(fn ->
      with {:ok, %Inbox{} = inbox} <- inbox(agent_id, @lock),
           true <- Map.take(inbox, Map.keys(expected)) == expected do
        update_inbox(inbox, attrs)
      else
        {:error, _} = error -> error
        _ -> {:error, :instance_revision_conflict}
      end
    end)
  end

  def prepare_apply(agent_id, expected, target) do
    transaction(fn ->
      with {:ok, %Inbox{} = inbox} <- inbox(agent_id, @lock),
           :ok <- current_revision(inbox, expected, target),
           {:ok, nil} <- head(agent_id) do
        update_inbox(inbox, %{target_version: target})
      else
        {:ok, %Item{}} -> {:error, :agent_busy}
        {:ok, nil} -> {:error, :agent_instance_not_found}
        {:error, _} = error -> error
      end
    end)
  end

  def put_signal(agent_id, envelope) do
    with {:ok, _} <- Agents.get(agent_id) do
      transaction(fn ->
        with {:ok, inbox} <- ensure_locked(agent_id) do
          accept(inbox, envelope, nil)
        end
      end)
    end
  end

  def create_session(agent_id, attrs) do
    with {:ok, attrs} <- Conversation.attributes(attrs),
         {:ok, _} <- Agents.get(agent_id) do
      transaction(fn ->
        with {:ok, inbox} <- ensure_locked(agent_id),
             :ok <- accepting(inbox),
             {:ok, inbox} <- pin(inbox, nil),
             {:ok, definition} <- Agents.load_definition(agent_id, inbox.definition_version),
             {:ok, _route} <- ai_route(definition) do
          Conversation.create(inbox, attrs)
        end
      end)
    end
  end

  def put_message(session_id, input, key) do
    with {:ok, session} <- Conversation.get_record(session_id) do
      transaction(fn ->
        with {:ok, inbox} <- ensure_locked(session.agent_id),
             {:ok, session} <- Conversation.get_record(session_id),
             {:ok, envelope} <- message_envelope(session_id, input, key) do
          accept(inbox, envelope, session)
        end
      end)
    end
  end

  def close_session(session_id) do
    with {:ok, session} <- Conversation.get_record(session_id) do
      transaction(fn ->
        with {:ok, _inbox} <- ensure_locked(session.agent_id),
             {:ok, session} <- Conversation.get_record(session_id),
             {:ok, nil} <-
               Item
               |> Ash.Query.filter(session_id == ^session_id and state in [:available, :claimed])
               |> Ash.Query.limit(1)
               |> read_one() do
          Conversation.close(session)
        else
          {:ok, %Item{}} -> {:error, :session_busy}
          {:error, _} = error -> error
        end
      end)
    end
  end

  def runnable(limit, cursor) do
    now = DateTime.utc_now()

    Inbox
    |> Ash.Query.filter(
      not is_nil(target_version) or
        exists(items, ack_pending == true and available_at <= ^now) or
        exists(items, not is_nil(sequence) and state == :claimed and available_at <= ^now) or
        (status == :active and
           exists(items, not is_nil(sequence) and state == :available and available_at <= ^now))
    )
    |> after_agent(cursor)
    |> Ash.Query.sort(agent_id: :asc)
    |> Ash.Query.limit(limit)
    |> Ash.read(@options)
    |> normalize()
  end

  defp after_agent(query, nil), do: query
  defp after_agent(query, cursor), do: Ash.Query.filter(query, agent_id > ^cursor)

  def head(agent_id) do
    Item
    |> Ash.Query.filter(
      agent_id == ^agent_id and not is_nil(sequence) and
        (state in [:available, :claimed] or ack_pending == true)
    )
    |> Ash.Query.sort(sequence: :asc)
    |> Ash.Query.limit(1)
    |> read_one()
  end

  def begin_submission(item, metadata) do
    transaction(fn ->
      with {:ok, %Inbox{status: :active, target_version: nil} = inbox} <-
             inbox(item.agent_id, @lock),
           {:ok, %Item{id: id, state: :available}} when id == item.id <- head(item.agent_id),
           true <- inbox.definition_version == item.definition_version do
        update_item(item, %{
          state: :claimed,
          claim_id: Jido.Id.uuid7(),
          attempt_count: item.attempt_count + 1,
          delivery: Map.put(metadata, "phase", "submitting")
        })
      else
        {:error, _} = error -> error
        _ -> {:error, :inbox_delivery_paused}
      end
    end)
  end

  def record_submission(item, metadata) do
    change_claim(item, fn current ->
      update_item(current, %{delivery: Map.merge(current.delivery, metadata)})
    end)
  end

  def mark(item, phase, delay_ms) do
    change_claim(item, fn current ->
      update_item(current, %{
        delivery: Map.put(current.delivery, "phase", phase),
        available_at: DateTime.add(DateTime.utc_now(), delay_ms, :millisecond)
      })
    end)
  end

  def release(item) do
    change_claim(item, fn current ->
      exhausted? = current.attempt_count >= @attempt_limit
      retry_ms = min(100 * 2 ** current.attempt_count, 5_000)

      update_item(current, %{
        state: if(exhausted?, do: :dead_letter, else: :available),
        failure_code: if(exhausted?, do: "admission_retry_limit"),
        failure_details: %{},
        claim_id: nil,
        delivery: %{"phase" => "unadmitted"},
        available_at: DateTime.add(DateTime.utc_now(), retry_ms, :millisecond)
      })
    end)
  end

  def reject(item, reason) when is_atom(reason) do
    change_claim(item, fn current ->
      update_item(current, %{
        state: :dead_letter,
        failure_code: Atom.to_string(reason),
        claim_id: nil,
        delivery: %{"phase" => "unadmitted"},
        completed_at: DateTime.utc_now()
      })
    end)
  end

  def settle(item, %Jido.AgentServer.TurnResult{turn_id: id} = result) when id == item.id do
    change_claim(item, fn current ->
      with :ok <- Conversation.publish(current, result),
           {:ok, delivery} <-
             canonical(%{
               "phase" => "settled",
               "status" => Atom.to_string(result.status),
               "reply" => result.reply && Jido.Signal.Codec.to_map(result.reply),
               "error" => Jido.Signal.Codec.boundary_value(result.error)
             }) do
        failure_code = failure_code(current, result)
        now = DateTime.utc_now()

        update_item(current, %{
          state: if(failure_code, do: :dead_letter, else: :completed),
          failure_code: failure_code,
          completed_at: now,
          available_at: now,
          delivery: delivery,
          ack_pending: true
        })
      end
    end)
  end

  defp failure_code(%{session_id: id}, %{status: :committed, reply: %{data: data}})
       when is_binary(id) do
    case Map.get(data, :status, data["status"]) do
      status when status in [:completed, "completed"] -> nil
      _ -> "session_response_failed"
    end
  end

  defp failure_code(_item, %{status: :committed}), do: nil
  defp failure_code(_item, %{status: status}), do: Atom.to_string(status)

  def acknowledged(item) do
    change_claim(item, fn current ->
      with {:ok, updated} <- update_item(current, %{ack_pending: false, claim_id: nil}),
           {:ok, inbox} <- inbox(item.agent_id, @lock),
           {:ok, _updated_inbox} <-
             update_inbox(inbox, %{last_delivered_at: DateTime.utc_now()}) do
        {:ok, updated}
      end
    end)
  end

  def get_item(id) when is_binary(id) do
    with {:ok, record} <- item(id), do: {:ok, receipt(record, false, true)}
  end

  def get_item(_id), do: {:error, :inbox_item_not_found}

  def list_items(agent_id, opts) when is_binary(agent_id) and is_list(opts) do
    with {:ok, _} <- readable_agent(agent_id),
         true <- Keyword.keyword?(opts) and Keyword.keys(opts) -- [:limit, :state] == [],
         limit when is_integer(limit) and limit in 1..200 <- Keyword.get(opts, :limit, 50),
         state
         when state in [nil, :queued, :running, :waiting, :completed, :failed, :discarded, :held] <-
           Keyword.get(opts, :state) do
      query =
        Item
        |> Ash.Query.filter(agent_id == ^agent_id)
        |> filter_state(state)
        |> Ash.Query.sort(received_at: :desc, id: :desc)
        |> Ash.Query.limit(limit)

      with {:ok, items} <- query |> Ash.read(@options) |> normalize() do
        {:ok, Enum.map(items, &receipt(&1, false, false))}
      end
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_inbox_options}
    end
  end

  def list_items(_agent_id, _opts), do: {:error, :invalid_inbox_options}

  def control(id, action) when is_binary(id) and action in [:retry, :discard] do
    with {:ok, observed} <- item(id) do
      transaction(fn ->
        with {:ok, inbox} <- inbox(observed.agent_id, @lock),
             {:ok, current} <- item(id),
             true <-
               current.sequence != nil and current.claim_id == nil and
                 (is_nil(current.delivery) or current.delivery["phase"] == "unadmitted"),
             :ok <- control_revision(inbox, current, action),
             {:ok, attrs} <- control_attrs(current, action),
             {:ok, updated} <- update_item(current, attrs) do
          {:ok, receipt(updated, false, true)}
        else
          false -> {:error, :inbox_item_not_retryable}
          {:error, _} = error -> error
        end
      end)
    end
  end

  def control(_id, _action), do: {:error, :inbox_item_not_found}

  defp control_revision(inbox, item, :retry) do
    with :ok <- accepting(inbox) do
      if inbox.definition_version == item.definition_version,
        do: :ok,
        else: {:error, :instance_revision_conflict}
    end
  end

  defp control_revision(_inbox, _item, :discard), do: :ok

  def set_status(agent_id, status) do
    with {:ok, _} <- Agents.get(agent_id) do
      transaction(fn ->
        with {:ok, inbox} <- ensure_locked(agent_id),
             {:ok, updated} <- update_inbox(inbox, %{status: status}) do
          {:ok, View.inbox(updated)}
        end
      end)
    end
  end

  def canonical(value) do
    with {:ok, json} <- Jason.encode(value), do: JSON.decode(json)
  rescue
    Protocol.UndefinedError -> {:error, :nonportable_runtime_data}
  end

  defp message_envelope(session_id, input, key) do
    with {:ok, signal} <-
           Jido.Signal.new(@request_type, %{"input" => input},
             source: @session_source <> session_id,
             id: key
           ),
         {:ok, encoded} <- Jido.Signal.Codec.serialize(signal),
         {:ok, envelope} <- JSON.decode(encoded) do
      {:ok, Map.delete(envelope, "time")}
    else
      {:error, _} -> {:error, :invalid_session_message}
    end
  end

  defp accept(inbox, envelope, session) do
    source = envelope["source"]
    id = envelope["id"]
    agent_id = inbox.agent_id

    query =
      Item
      |> Ash.Query.filter(agent_id == ^agent_id and signal_source == ^source and signal_id == ^id)
      |> Ash.Query.limit(1)

    case read_one(query) do
      {:ok, %Item{envelope: ^envelope, session_id: session_id} = item}
      when (is_nil(session) and is_nil(session_id)) or session.id == session_id ->
        {:ok, receipt(item, true, true)}

      {:ok, %Item{}} ->
        {:error, :idempotency_conflict}

      {:ok, nil} ->
        with :ok <- accepting(inbox),
             :ok <- session_matches(session, inbox),
             {:ok, inbox} <- pin(inbox, nil) do
          insert_item(inbox, envelope, session && session.id)
        end

      {:error, _} = error ->
        error
    end
  end

  defp insert_item(inbox, envelope, session_id) do
    now = DateTime.utc_now()

    attrs = %{
      id: Jido.Id.uuid7(),
      agent_id: inbox.agent_id,
      signal_id: envelope["id"],
      signal_source: envelope["source"],
      signal_type: envelope["type"],
      signal_subject: envelope["subject"],
      envelope: envelope,
      definition_version: inbox.definition_version,
      sequence: inbox.next_sequence,
      session_id: session_id,
      received_at: now,
      available_at: now
    }

    with {:ok, item} <-
           Ash.create(Item, attrs, Keyword.put(@options, :action, :create)) |> normalize(),
         {:ok, _} <-
           update_inbox(inbox, %{next_sequence: inbox.next_sequence + 1, last_received_at: now}) do
      {:ok, receipt(item, false, true)}
    end
  end

  defp session_matches(nil, _inbox), do: :ok
  defp session_matches(%Session{status: :closed}, _inbox), do: {:error, :session_closed}

  defp session_matches(
         %Session{document: document, agent_definition_version: version},
         %Inbox{definition_version: version}
       )
       when is_map(document),
       do: :ok

  defp session_matches(_session, _inbox), do: {:error, :session_definition_changed}

  defp ai_route(definition) do
    case Jido.Agent.Route.select(definition, @request_type) do
      {:ok, _} = result -> result
      {:error, _} -> {:error, :agent_ai_unavailable}
    end
  end

  defp current_revision(
         %Inbox{definition_version: expected, target_version: existing},
         expected,
         target
       )
       when existing in [nil, target], do: :ok

  defp current_revision(_inbox, _expected, _target), do: {:error, :instance_revision_conflict}

  defp accepting(%Inbox{target_version: nil}), do: :ok
  defp accepting(_inbox), do: {:error, :agent_revision_change_pending}

  defp pin(%Inbox{definition_version: nil} = inbox, nil) do
    with {:ok, head} <- Agents.get(inbox.agent_id), do: pin(inbox, head.definition_version)
  end

  defp pin(%Inbox{definition_version: nil} = inbox, version) do
    with {:ok, _definition} <- Agents.load_definition(inbox.agent_id, version) do
      update_inbox(inbox, %{definition_version: version})
    end
  end

  defp pin(%Inbox{definition_version: current} = inbox, version) when version in [nil, current],
    do: {:ok, inbox}

  defp pin(_inbox, _version), do: {:error, :instance_revision_conflict}

  defp ensure_locked(agent_id) do
    with {:ok, _} <- ensure_inbox(agent_id), do: inbox(agent_id, @lock)
  end

  defp existing_or_new_inbox(agent_id) do
    case find_binding(agent_id) do
      {:ok, nil} ->
        with {:ok, _} <- Agents.get(agent_id), do: ensure_inbox(agent_id)

      result ->
        result
    end
  end

  defp readable_agent(agent_id) do
    case find_binding(agent_id) do
      {:ok, nil} -> Agents.get(agent_id)
      result -> result
    end
  end

  defp inbox(id, opts), do: Ash.get(Inbox, id, @options ++ @not_found ++ opts) |> normalize()

  defp item(id) do
    case Ash.get(Item, id, @options ++ @not_found) |> normalize() do
      {:ok, nil} -> {:error, :inbox_item_not_found}
      result -> result
    end
  end

  defp read_one(query), do: Ash.read_one(query, @options) |> normalize()

  defp update_inbox(inbox, attrs),
    do: Ash.update(inbox, attrs, Keyword.put(@options, :action, :update)) |> normalize()

  defp update_item(item, attrs),
    do: Ash.update(item, attrs, Keyword.put(@options, :action, :transition)) |> normalize()

  defp change_claim(item, operation) do
    transaction(fn ->
      with {:ok, %Inbox{}} <- inbox(item.agent_id, @lock),
           {:ok, %Item{claim_id: claim} = current} when claim != nil and claim == item.claim_id <-
             item(item.id) do
        operation.(current)
      else
        {:error, _} = error -> error
        _ -> {:error, :stale_inbox_claim}
      end
    end)
  end

  defp transaction(operation) do
    Transaction.transact(fn ->
      case operation.() do
        {:ok, result} -> result
        {:error, reason} -> Transaction.halt(reason)
      end
    end)
  end

  defp normalize({:ok, _} = result), do: result
  defp normalize({:error, _}), do: {:error, :inbox_storage_error}

  defp control_attrs(%Item{state: :dead_letter}, :retry) do
    {:ok,
     %{
       state: :available,
       available_at: DateTime.utc_now(),
       attempt_count: 0,
       failure_code: nil,
       failure_details: %{},
       completed_at: nil
     }}
  end

  defp control_attrs(%Item{state: state}, :discard) when state in [:available, :dead_letter],
    do: {:ok, %{state: :discarded, completed_at: DateTime.utc_now()}}

  defp control_attrs(%Item{state: :discarded}, :discard), do: {:ok, %{}}
  defp control_attrs(_item, _action), do: {:error, :inbox_item_not_retryable}

  defp receipt(item, duplicate?, include_envelope?) do
    item
    |> View.item(include_envelope?)
    |> Map.drop([:claim_id, :claimed_until])
    |> Map.merge(%{
      kind: if(item.session_id, do: :session_message, else: :signal),
      state: public_state(item),
      definition_version: item.definition_version,
      session_id: item.session_id,
      duplicate?: duplicate?,
      result:
        if(item.delivery && item.delivery["phase"] == "settled",
          do: Map.drop(item.delivery, ["phase"])
        )
    })
  end

  defp public_state(%Item{sequence: nil, state: state}) when state in [:available, :claimed],
    do: :held

  defp public_state(%Item{state: :available}), do: :queued
  defp public_state(%Item{state: :dead_letter}), do: :failed
  defp public_state(%Item{state: :claimed, delivery: %{"phase" => "waiting"}}), do: :waiting
  defp public_state(%Item{state: :claimed, delivery: %{"phase" => "held"}}), do: :held
  defp public_state(%Item{state: :claimed}), do: :running
  defp public_state(%Item{state: state}), do: state

  defp filter_state(query, nil), do: query

  defp filter_state(query, :queued),
    do: Ash.Query.filter(query, state == :available and not is_nil(sequence))

  defp filter_state(query, :failed), do: Ash.Query.filter(query, state == :dead_letter)

  defp filter_state(query, :waiting),
    do: Ash.Query.filter(query, state == :claimed and get_path(delivery, ["phase"]) == "waiting")

  defp filter_state(query, :held) do
    Ash.Query.filter(
      query,
      (is_nil(sequence) and state in [:available, :claimed]) or
        (state == :claimed and get_path(delivery, ["phase"]) == "held")
    )
  end

  defp filter_state(query, :running) do
    Ash.Query.filter(
      query,
      state == :claimed and not is_nil(sequence) and
        get_path(delivery, ["phase"]) not in ["waiting", "held"]
    )
  end

  defp filter_state(query, state), do: Ash.Query.filter(query, state == ^state)
end
