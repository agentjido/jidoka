defmodule Jidoka.Chat.Replies do
  @moduledoc false

  import Ecto.Query, only: [from: 2]
  require Ash.Query

  alias Jido.Chat.Message

  alias Jidoka.Chat.{
    Domain,
    History,
    Interaction,
    Posts,
    ReplyWork,
    RoomMessage,
    Rooms,
    Storage,
    Summaries,
    TurnEvents
  }

  @opts [domain: Domain, authorize?: false]
  @open [:pending, :prepared, :published]
  @available_topic "chat:reply_work"
  @agent_reply_budget 4
  @agent_reply_window_ms 120_000

  @doc "Adds reply work for a committed message."
  def enqueue(message, members, receipt) do
    mentions = message |> Message.to_map() |> History.mentions()

    selected =
      Enum.filter(members, fn member ->
        selected?(member, message.actor, mentions) and
          within_agent_budget?(message.room_id, member.principal_key, message.actor)
      end)

    case selected do
      [] ->
        {:ok, false}

      selected ->
        with {:ok, record} <- Ash.get(RoomMessage, message.id, @opts) do
          enqueue_selected(selected, record, message.id, receipt)
        end
    end
  end

  defp enqueue_selected(selected, record, message_id, receipt) do
    Enum.reduce_while(selected, {:ok, true}, fn member, success ->
      with {:ok, work} <- enqueue_one(record, Rooms.identity(member.principal_key)),
           :ok <- record_link_write(work.id, message_id, receipt) do
        {:cont, success}
      else
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp record_link_write(_turn_id, _message_id, nil), do: :ok

  defp record_link_write(turn_id, message_id, receipt) do
    details = receipt |> Map.drop([:turn_id, :call_id]) |> Map.put(:message_id, message_id)

    TurnEvents.record(
      turn_id,
      :link_write,
      System.system_time(:millisecond),
      details
    )
  end

  @doc "Subscribes the calling process to notifications about reply work."
  def subscribe_available, do: Phoenix.PubSub.subscribe(Jidoka.PubSub, @available_topic)

  @doc "Notifies reply workers that work could be available."
  def notify_available do
    TurnEvents.queued()
    Phoenix.PubSub.broadcast(Jidoka.PubSub, @available_topic, :chat_reply_work_available)
  end

  @doc "Adds reply work for a prompt."
  def enqueue_prompt(message, agent_id, nil) do
    with {:ok, record} <- Ash.get(RoomMessage, message.id, @opts),
         {:ok, work} <- enqueue_one(record, {:agent, agent_id}) do
      {:ok, work.id}
    else
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  def enqueue_prompt(message, agent_id, %Message{}) do
    id = work_id(message.room_id, message.id, agent_id)

    case get(id) do
      {:ok, %{id: ^id}} -> {:ok, id}
      {:ok, nil} -> {:error, :turn_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp selected?(%{principal_key: "agent:" <> id} = member, actor, mentions) do
    case {actor.kind, member.response_policy} do
      {:agent, _policy} when actor.id == id -> false
      {_, :manual} -> false
      {:human, :always} -> true
      {_, _policy} -> member.principal_key in mentions
    end
  end

  defp selected?(_member, _actor, _mentions), do: false

  # An Agent can ask another Agent by mention, and the answer returns to the
  # Agent that asked. This budget stops two Agents from answering each other
  # without end. It counts the recent work that Agents started for one Agent.
  defp within_agent_budget?(_room_id, _principal_key, %{kind: kind}) when kind != :agent, do: true

  defp within_agent_budget?(room_id, "agent:" <> agent_id, _actor) do
    since = System.system_time(:millisecond) - @agent_reply_window_ms

    query =
      from work in "jidoka_chat_reply_work",
        join: trigger in "jidoka_chat_messages",
        on: trigger.id == work.trigger_id,
        where:
          work.room_id == ^room_id and work.agent_id == ^agent_id and
            like(trigger.author_key, "agent:%") and trigger.occurred_at_ms > ^since,
        select: count()

    Jidoka.Storage.repo().one(query) < @agent_reply_budget
  end

  defp within_agent_budget?(_room_id, _principal_key, _actor), do: false

  # The Agent that asked gets one Turn with the answer. An automatic reply to
  # that Turn does not go back again, so the exchange ends there.
  defp return_to_requester(work, reply) do
    with {:ok, %RoomMessage{author_key: "agent:" <> requester} = trigger} <-
           Ash.get(RoomMessage, work.trigger_id, [not_found_error?: false] ++ @opts),
         true <- requester != work.agent_id,
         nil <- Message.from_map(trigger.payload).metadata["reply_work_id"],
         {:ok, members} <- Rooms.active_members(work.room_id),
         %{response_policy: policy} when policy != :manual <-
           Enum.find(members, &(&1.principal_key == "agent:" <> requester)),
         true <- within_agent_budget?(work.room_id, "agent:" <> requester, reply.actor),
         {:ok, record} <- Ash.get(RoomMessage, reply.id, @opts),
         {:ok, _work} <- enqueue_one(record, {:agent, requester}) do
      :ok
    else
      {:error, _reason} -> {:error, :chat_storage_error}
      _not_returned -> :ok
    end
  end

  # A published reply can add work for the Agent that asked.
  defp returned?(work) do
    reply = reply_id(work.id)

    Jidoka.Storage.repo().exists?(
      from returned in "jidoka_chat_reply_work", where: returned.trigger_id == ^reply
    )
  end

  defp enqueue_one(record, {:agent, agent_id}) do
    Ash.create(
      ReplyWork,
      %{
        id: work_id(record.room_id, record.id, agent_id),
        room_id: record.room_id,
        agent_id: agent_id,
        trigger_id: record.id,
        scope: if(record.thread_id, do: "thread:" <> record.thread_id, else: "timeline"),
        sequence: record.sequence
      },
      [action: :create] ++ @opts
    )
    |> result()
  end

  @doc "Reads the reply status for a thread."
  def thread_status(room_id, root_id, caller) do
    thread = "thread:" <> root_id

    ReplyWork
    |> Ash.Query.filter(
      room_id == ^room_id and (trigger_id == ^root_id or scope == ^thread) and
        (status in [:pending, :prepared] or not is_nil(failure))
    )
    |> Ash.Query.sort(sequence: :desc, id: :asc)
    |> Ash.Query.limit(50)
    |> Ash.Query.load(:trigger)
    |> Ash.read(@opts)
    |> case do
      {:ok, work} -> {:ok, Enum.map(work, &status_view(&1, caller))}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  @doc "Reads the reply status for a room."
  def room_status(room_id, agent_id, caller) do
    ReplyWork
    |> Ash.Query.filter(room_id == ^room_id and agent_id == ^agent_id)
    |> Ash.Query.sort(sequence: :desc, id: :asc)
    |> Ash.Query.limit(50)
    |> Ash.Query.load(:trigger)
    |> Ash.read(@opts)
    |> case do
      {:ok, [latest | _] = work} ->
        statuses =
          for item <- work,
              item.status in [:pending, :prepared] or
                (item.id == latest.id and is_binary(item.failure)),
              do: status_view(item, caller)

        {:ok, statuses}

      {:ok, []} ->
        {:ok, []}

      {:error, _reason} ->
        {:error, :chat_storage_error}
    end
  end

  defp status_view(work, caller) do
    {:ok, outcome} = outcome(work)

    %{
      id: work.id,
      agent_id: work.agent_id,
      message_id: work.trigger_id,
      status: outcome.status,
      owned?: work.trigger.author_key == caller
    }
  end

  @doc "Gets the next available reply work."
  def next do
    now = System.system_time(:millisecond)

    ReplyWork
    |> Ash.Query.filter(status in ^@open and retry_after <= ^now)
    |> Ash.Query.sort([:sequence, :id])
    |> Ash.Query.limit(1)
    |> Ash.read_one(@opts)
    |> wrap()
  end

  @doc "Reads the first time at which deferred work can retry."
  def next_retry_at do
    ReplyWork
    |> Ash.Query.filter(status in ^@open)
    |> Ash.Query.select([:retry_after])
    |> Ash.Query.sort(:retry_after)
    |> Ash.Query.limit(1)
    |> Ash.read_one(@opts)
    |> case do
      {:ok, nil} -> {:ok, nil}
      {:ok, record} -> {:ok, record.retry_after}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  @doc "Reads reply work by ID."
  def get(id), do: Ash.get(ReplyWork, id, [not_found_error?: false] ++ @opts) |> wrap()

  @doc "Reads bounded reply work metadata without loading prompts or replies."
  def inspect_work(filter) do
    query =
      from work in "jidoka_chat_reply_work",
        left_join: message in "jidoka_chat_messages",
        on: message.id == work.trigger_id,
        order_by: [desc: message.occurred_at_ms, desc: work.sequence, asc: work.id],
        limit: 51,
        select: %{
          id: work.id,
          room_id: work.room_id,
          agent_id: work.agent_id,
          trigger_id: work.trigger_id,
          session_id: work.session_id,
          status: work.status,
          failure: work.failure,
          retry_after: work.retry_after,
          trigger_author: message.author_key,
          queued_at: message.occurred_at_ms
        }

    filtered =
      case filter do
        :recent ->
          query

        :failures ->
          from [work] in query,
            where:
              (not is_nil(work.failure) and work.failure != "cancelled") or
                (work.status in ["pending", "prepared", "published"] and work.retry_after > 0)

        {field, id} when field in [:id, :room_id, :agent_id, :session_id] and is_binary(id) ->
          from [work] in query, where: field(work, ^field) == ^id
      end

    {:ok, Jidoka.Storage.repo().all(filtered)}
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :chat_storage_error}
  end

  @doc "Reads the timestamp of a published reply without reading its body."
  def publication_time(turn_id) do
    id = reply_id(turn_id)

    query =
      from message in "jidoka_chat_messages",
        where: message.id == ^id,
        select: message.occurred_at_ms

    Jidoka.Storage.repo().one(query)
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      nil
  end

  @doc false
  def trace_message(turn_id, stage) when stage in [:submitted, :published] do
    case get(turn_id) do
      {:ok, %{room_id: room, trigger_id: trigger}} ->
        id = if stage == :submitted, do: trigger, else: reply_id(turn_id)
        History.read(room, nil, {:message_view, id})

      {:ok, nil} ->
        {:error, :turn_not_found}

      {:error, _reason} = error ->
        error
    end
  end

  @doc "Finds reply work with missing Room or trigger records."
  def missing_references do
    query =
      from work in "jidoka_chat_reply_work",
        left_join: room in "jidoka_chat_rooms",
        on: room.id == work.room_id,
        left_join: message in "jidoka_chat_messages",
        on: message.id == work.trigger_id and message.room_id == work.room_id,
        where: is_nil(room.id) or is_nil(message.id),
        order_by: [desc: work.sequence, asc: work.id],
        limit: 51,
        select: %{
          id: work.id,
          room_id: work.room_id,
          agent_id: work.agent_id,
          room_missing?: is_nil(room.id),
          trigger_missing?: is_nil(message.id)
        }

    {:ok, Jidoka.Storage.repo().all(query)}
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :chat_storage_error}
  end

  @doc "Counts reply work without reading message contents."
  def reply_work_counts do
    query =
      from work in "jidoka_chat_reply_work",
        group_by: work.status,
        select: {work.status, count()}

    counts = Jidoka.Storage.repo().all(query) |> Map.new()
    {:ok, Enum.map(@open ++ [:done], &{&1, Map.get(counts, Atom.to_string(&1), 0)})}
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :chat_storage_error}
  end

  @doc "Lists up to 20 sessions by the time of their latest successful Chat turn."
  def recent_sessions(agent_id) do
    query =
      from work in "jidoka_chat_reply_work",
        join: trigger in "jidoka_chat_messages",
        on: trigger.id == work.trigger_id,
        where:
          work.agent_id == ^agent_id and not is_nil(work.session_id) and
            work.status in ["published", "done"] and is_nil(work.failure),
        group_by: [work.session_id, work.room_id],
        order_by: [desc: max(trigger.occurred_at_ms), asc: work.session_id],
        limit: 20,
        select: %{id: work.session_id, room_id: work.room_id, at: max(trigger.occurred_at_ms)}

    {:ok, Jidoka.Storage.repo().all(query)}
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :chat_storage_error}
  end

  @doc "Finds the Operator reply work for a message."
  def operator_work_for_message(room_id, message_id),
    do: work_for_turn(room_id, "operator", work_id(room_id, message_id, "operator"))

  @doc "Finds the reply work for a given Turn."
  def work_for_turn(room_id, agent_id, id) do
    case get(id) do
      {:ok, %{room_id: ^room_id, agent_id: ^agent_id} = work} -> {:ok, work}
      {:ok, _work} -> {:error, :turn_not_found}
      {:error, _reason} = error -> error
    end
  end

  @doc "Reads the result of reply work."
  def outcome(%{id: id, status: status}) when status in [:pending, :prepared],
    do: {:ok, %{id: id, status: :pending}}

  def outcome(%{id: id, failure: "cancelled"}), do: {:ok, %{id: id, status: :cancelled}}

  def outcome(%{id: id, failure: failure}) when is_binary(failure),
    do: {:ok, %{id: id, status: :failed, error: failure}}

  def outcome(%{id: id, room_id: room_id}) do
    case Storage.get_message(Domain, reply_id(id)) do
      {:ok, %Message{room_id: ^room_id} = reply} ->
        {:ok,
         %{id: id, status: :completed, reply: %{id: reply.id, text: Message.fallback_text(reply)}}}

      _missing ->
        {:error, :chat_storage_error}
    end
  end

  @doc "Checks for earlier reply work that can block this work."
  def earlier?(work) do
    ReplyWork
    |> Ash.Query.filter(
      room_id == ^work.room_id and agent_id == ^work.agent_id and
        scope == ^work.scope and sequence < ^work.sequence and status in ^@open
    )
    |> Ash.exists(@opts)
  end

  @doc "Checks for unfinished work for the Agent in this Chat."
  def open?(room_id, agent_id) do
    ReplyWork
    |> Ash.Query.filter(room_id == ^room_id and agent_id == ^agent_id and status in ^@open)
    |> Ash.exists(@opts)
  end

  @doc "Reads previous work related to a reply."
  def previous(work) do
    ReplyWork
    |> Ash.Query.filter(
      room_id == ^work.room_id and agent_id == ^work.agent_id and
        scope == ^work.scope and sequence < ^work.sequence and status == :done and
        is_nil(failure) and not is_nil(session_id)
    )
    |> Ash.Query.sort(sequence: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one(@opts)
    |> wrap()
  end

  @doc "Prepares reply work for the requested run."
  def prepare(id, session_id, previous_id) do
    with {:ok, %{status: :pending} = work} <- get(id),
         {:ok, room} <- Rooms.get(work.room_id, "agent:" <> work.agent_id),
         _summary = Summaries.refresh_before(work.room_id, work.scope, work.sequence),
         {:ok, context} <-
           Jidoka.Chat.read_history(
             {:agent, work.agent_id},
             work.room_id,
             context_query(work, room)
           ) do
      saved = %{"packet" => context, "previous_session_id" => previous_id}

      Rooms.transact(work.room_id, fn ->
        traced_transition(
          work,
          :pending,
          %{status: :prepared, context: saved, session_id: session_id, retry_after: 0},
          :prepared
        )
      end)
      |> announce_transition()
    else
      {:ok, _work} -> {:error, :reply_conflict}
      {:error, _reason} = error -> error
    end
  end

  defp context_query(
         %{scope: "timeline", agent_id: agent, trigger_id: id},
         %{direct_agent_id: agent}
       ),
       do: {:context, id, :room}

  defp context_query(work, _room), do: {:context, work.trigger_id}

  @doc "Cancels the selected reply work when it is pending."
  def cancel(work) do
    with {:ok, {saved, event}} <- Rooms.transact(work.room_id, fn -> cancel_work(work.id) end) do
      if event do
        announce_transition({:ok, {saved, event}})
        notify_turn(saved)
      end

      outcome(saved)
    end
  end

  defp cancel_work(id) do
    case get(id) do
      {:ok, %{failure: "cancelled"} = current} -> {:ok, {current, nil}}
      {:ok, %{status: :pending} = current} -> save_cancellation(current, :done)
      {:ok, %{status: :prepared} = current} -> save_cancellation(current, :published)
      {:ok, _current} -> {:error, :turn_not_cancelable}
      {:error, _reason} = error -> error
    end
  end

  defp save_cancellation(work, next_status) do
    traced_transition(work, work.status, %{status: next_status, failure: "cancelled"}, :cancelled)
  end

  @doc "Saves and publishes the result of reply work."
  def publish(work, outcome) do
    result =
      Rooms.transact(work.room_id, fn ->
        publish_locked(work.id, outcome)
      end)
      |> announce_transition()

    with {:ok, saved} <- result do
      notify_turn(saved)

      notify_published(saved)
    end

    result
  end

  defp notify_published(saved) do
    if is_nil(saved.failure) do
      Posts.notify_native(saved.room_id, reply_id(saved.id))
      if returned?(saved), do: notify_available()
    end
  end

  @doc "Gets the notification topic for reply work."
  def topic(id), do: "chat_turn:" <> id

  defp notify_turn(work) do
    Posts.notify_room(work.room_id)

    Phoenix.PubSub.broadcast(
      Jidoka.PubSub,
      topic(work.id),
      {:chat_turn_changed, work.room_id, work.agent_id, work.id}
    )
  end

  @doc "Marks reply work complete."
  def complete(work) do
    Rooms.transact(work.room_id, fn ->
      traced_transition(
        work,
        :published,
        %{status: :done, context: nil, retry_after: 0},
        :completed
      )
    end)
    |> announce_transition()
  end

  @doc "Sets reply work aside for a later retry."
  def defer(work, reason) do
    retry_at = System.system_time(:millisecond) + 2_000

    Rooms.transact(work.room_id, fn ->
      traced_transition(work, work.status, %{retry_after: retry_at}, :retry_scheduled, %{
        reason: reason,
        retry_at: retry_at
      })
    end)
    |> announce_transition()
  end

  defp traced_transition(work, expected, attrs, stage, details \\ %{}) do
    with {:ok, saved} <- transition(work, expected, attrs),
         at = System.system_time(:millisecond),
         :ok <- TurnEvents.record(work.id, stage, at, details) do
      {:ok, {saved, {stage, at, details}}}
    end
  end

  defp announce_transition({:ok, {work, {stage, at, details}}}) do
    TurnEvents.notify(work.id, stage)

    :telemetry.execute(
      [:jidoka, :runtime, :turn],
      %{system_time: at},
      Map.merge(details, %{turn_id: work.id, stage: stage})
    )

    {:ok, work}
  end

  defp announce_transition({:error, _reason} = error), do: error

  defp publish_result(work, {:ok, text}) do
    case Rooms.lock_for_post(work.room_id, "agent:" <> work.agent_id) do
      {:ok, _room} ->
        message =
          Message.new(%{
            id: reply_id(work.id),
            room_id: work.room_id,
            actor: %{kind: :agent, id: work.agent_id},
            role: :assistant,
            content: Interaction.content(text, recipient(work.context["packet"])),
            reply_to_id: work.trigger_id,
            metadata: %{"reply_work_id" => work.id}
          })

        with {:ok, _message} <- Storage.append_message(Domain, message),
             :ok <- return_to_requester(work, message),
             do: {:ok, nil}

      {:error, :room_not_found} ->
        {:ok, "membership_removed"}

      {:error, _reason} = error ->
        error
    end
  end

  defp publish_result(_work, {:error, reason}) when is_atom(reason),
    do: {:ok, Atom.to_string(reason)}

  defp recipient(%{trigger: %{author: %{kind: :human, id: id}}}), do: "human:" <> id

  defp recipient(%{"trigger" => %{"author" => %{"kind" => "human", "id" => id}}}),
    do: "human:" <> id

  defp recipient(_packet), do: nil

  defp transition(work, expected, attrs) do
    case Ash.get(ReplyWork, work.id, [not_found_error?: false] ++ @opts) do
      {:ok, %{status: ^expected} = record} ->
        Ash.update(record, attrs, [action: :update] ++ @opts) |> wrap()

      {:ok, _other} ->
        {:error, :reply_conflict}

      {:error, _reason} ->
        {:error, :chat_storage_error}
    end
  end

  defp wrap({:ok, nil}), do: {:ok, nil}

  defp wrap({:ok, record}),
    do:
      {:ok,
       Map.from_struct(record)
       |> Map.take([
         :id,
         :room_id,
         :agent_id,
         :trigger_id,
         :scope,
         :sequence,
         :status,
         :retry_after,
         :session_id,
         :context,
         :failure
       ])}

  defp wrap(error), do: result(error)

  defp result({:ok, _value} = result), do: result
  defp result({:error, _reason}), do: {:error, :chat_storage_error}

  defp work_id(room_id, message_id, agent_id),
    do: stable_id("reply_", [room_id, message_id, agent_id])

  defp reply_id(work_id), do: stable_id("msg_", [work_id])

  defp stable_id(prefix, values),
    do:
      prefix <>
        (:crypto.hash(:sha256, Jason.encode!(values)) |> Base.url_encode64(padding: false))

  defp publish_locked(id, outcome) do
    with {:ok, %{status: status} = current} when status in [:pending, :prepared] <-
           get(id),
         {:ok, failure} <- publish_result(current, outcome) do
      stage = if is_nil(failure), do: :reply_published, else: :failed

      traced_transition(
        current,
        status,
        %{status: :published, failure: failure, retry_after: 0},
        stage,
        %{reason: failure}
      )
    else
      {:ok, _other} -> {:error, :reply_conflict}
      {:error, _reason} = error -> error
    end
  end
end
