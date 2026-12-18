defmodule Jidoka.Chat do
  use Boundary, deps: [Jidoka.{Jido, Repo, Storage}]

  @moduledoc """
  Room operations for authenticated callers.

  Pass an authenticated user or a typed identity from trusted Agent execution.
  For human requests, resolve eligible participants within the installation
  before calling this API. An Agent can invite an identity with which it shares
  active room membership. Results contain room views and portable messages.
  """

  alias Jido.Chat.Message

  alias Jidoka.Chat.{
    Attachments,
    Domain,
    History,
    Interaction,
    NativeRuntime,
    Posts,
    Replies,
    Rooms,
    Storage,
    Store,
    Summaries,
    TurnEvents,
    TurnHistory
  }

  @type principal :: {:human | :agent, String.t()} | %{id: String.t()} | String.t()
  @type room_id :: String.t()
  @type response_policy :: :always | :mentioned | :manual
  @type room_settings :: %{
          optional(:title) => String.t(),
          optional(:access) => :invite_only | :open,
          optional(:status) => :open | :closed
        }
  @type post :: %{
          optional(:text) => String.t(),
          optional(:thread_id) => String.t() | nil,
          optional(:reply_to_id) => String.t() | nil,
          optional(:mentions) => [principal()],
          optional(:attachments) => [%{filename: String.t(), bytes: binary()}]
        }

  @doc "Returns the file count and byte limits for one Chat post."
  defdelegate attachment_limits(), to: Attachments, as: :limits

  @doc "Creates an independent group for up to 50 active participants."
  @spec create_group(principal(), [principal()], room_settings()) ::
          {:ok, map()} | {:error, atom()}
  def create_group(caller, participants, attrs \\ %{}),
    do: create(:group, caller, participants, attrs)

  @doc "Opens the DM for the complete set of two to four participants, including the caller."
  @spec open_dm(principal(), [principal()], room_settings()) :: {:ok, map()} | {:error, atom()}
  def open_dm(caller, participants, attrs \\ %{}), do: create(:dm, caller, participants, attrs)

  @doc "Opens the direct message with one Agent that the caller has permission to prompt."
  def start_conversation(caller, agent_id, retry_key) do
    with {:ok, _room} = result <- Rooms.start_conversation(caller, agent_id, retry_key) do
      NativeRuntime.reconcile_runtime()
      result
    end
  end

  defp create(kind, caller, participants, attrs) do
    with {:ok, _room} = result <- Rooms.create(kind, caller, participants, attrs) do
      NativeRuntime.reconcile_runtime()
      result
    end
  end

  @doc "Creates a group with the caller and the supplied Agent IDs."
  def create_room(caller, agent_ids, attrs \\ %{}, opts \\ [])

  def create_room(caller, agent_ids, attrs, []) when is_list(agent_ids),
    do: create_group(caller, Enum.map(agent_ids, &{:agent, &1}), attrs)

  def create_room(_caller, _agent_ids, _attrs, _opts), do: {:error, :invalid_room}

  @doc "Returns one room visible to the caller."
  @spec get_room(principal(), room_id()) :: {:ok, map()} | {:error, atom()}
  def get_room(caller, room_id) do
    with {:ok, key} <- Rooms.principal(caller), do: Rooms.get(room_id, key)
  end

  @doc "Lists the caller's rooms with a cursor for the next page."
  @spec list_rooms(principal(), keyword()) :: {:ok, map()} | {:error, atom()}
  def list_rooms(caller, opts \\ []) do
    with {:ok, key} <- Rooms.principal(caller), do: Rooms.list(key, opts)
  end

  @doc "Changes room settings if the caller owns the room and the revision matches."
  @spec update_room(principal(), room_id(), pos_integer(), room_settings()) ::
          {:ok, map()} | {:error, atom()}
  def update_room(caller, room_id, revision, attrs) do
    with {:ok, _room} = result <- Rooms.configure(room_id, caller, revision, attrs) do
      NativeRuntime.reconcile_runtime()
      Posts.notify_room(room_id)
      result
    end
  end

  @doc "Joins an open group."
  def join_room(caller, room_id), do: Rooms.change(room_id, caller, caller, {:join, nil})

  @doc "Adds a participant to a group or changes that participant's response policy."
  def add_member(caller, room_id, participant, response_policy \\ nil) do
    with {:ok, _room} = result <-
           Rooms.change(room_id, caller, participant, {:join, response_policy}) do
      Posts.notify_room(room_id)
      result
    end
  end

  @doc "Leaves a group."
  def leave_room(caller, room_id), do: remove_member(caller, room_id, caller)

  @doc "Removes a participant from a group."
  def remove_member(caller, room_id, participant) do
    with {:ok, key} <- Rooms.principal(participant),
         {:ok, _room} = result <- Rooms.change(room_id, caller, participant, :leave) do
      Phoenix.PubSub.broadcast(Jidoka.PubSub, Posts.topic(room_id, key), {:chat_changed, room_id})
      result
    end
  end

  @doc "Returns the ordered shared transcript visible to the caller."
  def list_messages(caller, room_id, opts \\ []) do
    with {:ok, key} <- Rooms.principal(caller),
         {:ok, _room} <- Rooms.access(room_id, key) do
      Storage.list_messages(Domain, room_id, opts)
    end
  end

  @doc "Reads an exact message, a thread, participant activity, or bounded context."
  @spec read_history(principal(), room_id(), tuple()) :: {:ok, term()} | {:error, atom()}
  def read_history(caller, room_id, query) do
    with {:ok, key} <- Rooms.principal(caller),
         {:ok, _room} <- Rooms.access(room_id, key),
         {:ok, result} <- History.read(room_id, key, query) do
      Interaction.present(result, room_id, key)
    end
  end

  @doc "Searches the saved Turn entries visible to this room principal."
  defdelegate search_turn_history(caller, room_id, input), to: TurnHistory, as: :search

  @doc "Reads saved Turn entries in Session order."
  defdelegate read_turn_history(caller, room_id, input), to: TurnHistory, as: :read

  @doc false
  def turn_history_work({:pending, now, limit}), do: TurnHistory.pending(now, limit)
  def turn_history_work({:update, turn, next}), do: TurnHistory.update_pending(turn, next)
  def turn_history_work({:trigger_text, turn}), do: TurnHistory.trigger_text(turn)
  def turn_history_work(:requeue), do: TurnHistory.requeue()

  @doc "Posts a Chat card choice and queues a reply from the Agent that sent the card."
  defdelegate respond_to_interaction(caller, room_id, message_id, option_id),
    to: Posts,
    as: :respond

  @doc false
  defdelegate interaction_instructions(), to: Interaction, as: :instructions

  @doc "Returns a bounded batch of source messages for the next summary revision."
  def summary_batch(caller, room_id, thread_id \\ nil) do
    with {:ok, key} <- Rooms.principal(caller),
         {:ok, _room} <- Rooms.access(room_id, key) do
      Summaries.batch(room_id, thread_id)
    end
  end

  @doc "Saves derived text from a summary batch under a room owner's authority."
  def save_summary(caller, room_id, thread_id, revision, source_ids, text) do
    with {:ok, key} <- Rooms.principal(caller),
         {:ok, room} <- Rooms.get(room_id, key),
         true <- Map.get(room, :owner, {:human, room.owner_user_id}) == Rooms.identity(key) do
      Summaries.save(room_id, thread_id, revision, source_ids, text)
    else
      false -> {:error, :room_not_found}
      {:error, _reason} = error -> error
    end
  end

  @doc "Commits a post under the caller's identity. An idempotency key permits safe retries."
  @spec post_message(principal(), room_id(), post() | String.t(), keyword()) ::
          {:ok, Message.t()} | {:error, atom()}
  def post_message(caller, room_id, post, opts \\ []), do: Posts.post(caller, room_id, post, opts)

  @doc "Saves a prompt and queues one reply from the conversation's Agent."
  defdelegate prompt(caller, room_id, agent_id, text, retry_key), to: Posts

  @doc false
  defdelegate scheduled_prompt(owner, room_id, agent_id, text, occurrence), to: Posts

  @doc "Reads a durable turn outcome in a conversation owned by the caller."
  def get_turn(caller, room_id, agent_id, turn_id) do
    with {:ok, work} <- authorized_turn(caller, room_id, agent_id, turn_id) do
      with {:ok, outcome} <- Replies.outcome(work),
           do: {:ok, Map.put(outcome, :message_id, work.trigger_id)}
    end
  end

  @doc "Reads pending and failed reply status for a thread in an accessible room."
  def thread_reply_status(caller, room_id, root_id) do
    with {:ok, key} <- Rooms.principal(caller),
         {:ok, _room} <- Rooms.access(room_id, key),
         {:ok, %{thread_id: nil}} <- History.read(room_id, key, {:message, root_id}) do
      Replies.thread_status(room_id, root_id, key)
    else
      {:ok, _reply} -> {:error, :thread_not_found}
      {:error, _reason} = error -> error
    end
  end

  @doc "Reads active replies and the latest reply outcome in a private Operator room."
  def operator_reply_status(caller, room_id) do
    with {:ok, owner} <- operator_room_owner(caller, room_id) do
      Replies.room_status(room_id, "operator", "human:" <> owner)
    end
  end

  @doc "Reads pending replies and the latest failure in the caller's private Agent Chat."
  def private_reply_status(caller, room_id) do
    with {:ok, "human:" <> owner = key} <- Rooms.principal(caller),
         {:ok, %{owner: {:human, ^owner}, direct_agent_id: agent}} <-
           Rooms.get(room_id, key) do
      Replies.room_status(room_id, agent, key)
    else
      _unavailable -> {:error, :room_not_found}
    end
  end

  @doc false
  def operator_reply_session(caller, room_id, message_id) when is_binary(message_id) do
    with {:ok, _owner} <- operator_room_owner(caller, room_id) do
      case Replies.operator_work_for_message(room_id, message_id) do
        {:ok, work} -> {:ok, {work.session_id, work.id}}
        {:error, :turn_not_found} -> {:ok, {nil, nil}}
        {:error, _reason} = error -> error
      end
    end
  end

  def operator_reply_session(_caller, _room_id, _message_id), do: {:error, :room_not_found}

  @doc "Subscribes the calling process to changes to one accessible turn."
  def subscribe_turn(caller, room_id, agent_id, turn_id) do
    with {:ok, _work} <- authorized_turn(caller, room_id, agent_id, turn_id) do
      Phoenix.PubSub.subscribe(Jidoka.PubSub, Replies.topic(turn_id))
    end
  end

  @doc "Unsubscribes the calling process from a turn."
  def unsubscribe_turn(turn_id),
    do: Phoenix.PubSub.unsubscribe(Jidoka.PubSub, Replies.topic(turn_id))

  @doc false
  def authorized_turn(caller, room_id, agent_id, turn_id) do
    with {:ok, key} <- Rooms.principal(caller),
         {:ok, room} <- Rooms.access(room_id, key),
         {:ok, work} <- Replies.work_for_turn(room_id, agent_id, turn_id),
         {:ok, message} <- History.read(room_id, key, {:message, work.trigger_id}),
         true <- owns_turn?(room, key, message.actor) do
      {:ok, work}
    else
      false -> {:error, :room_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp owns_turn?(%{owner_user_id: owner}, "human:" <> caller, %{kind: :system, id: "scheduler"}),
    do: owner == caller

  defp owns_turn?(_room, key, %{kind: kind, id: id}), do: {kind, id} == Rooms.identity(key)

  @doc "Subscribes the calling process to room change notifications."
  def subscribe(caller, room_id) do
    with {:ok, key} <- Rooms.principal(caller),
         {:ok, _room} <- Rooms.access(room_id, key) do
      Phoenix.PubSub.subscribe(Jidoka.PubSub, Posts.topic(room_id, key))
    end
  end

  @doc "Unsubscribes the calling process from room change notifications."
  def unsubscribe(caller, room_id) do
    with {:ok, key} <- Rooms.principal(caller),
         do: Phoenix.PubSub.unsubscribe(Jidoka.PubSub, Posts.topic(room_id, key))
  end

  @doc "Subscribes the owner of a private Operator room to live reply text."
  def subscribe_reply_progress(caller, room_id) do
    with {:ok, owner_id} <- operator_room_owner(caller, room_id) do
      Phoenix.PubSub.subscribe(Jidoka.PubSub, reply_progress_topic(owner_id, room_id))
    end
  end

  @doc "Unsubscribes the calling process from live reply text."
  def unsubscribe_reply_progress(caller, room_id) do
    with {:ok, "human:" <> owner_id} <- Rooms.principal(caller) do
      Phoenix.PubSub.unsubscribe(Jidoka.PubSub, reply_progress_topic(owner_id, room_id))
    end
  end

  @doc false
  def publish_reply_progress(owner, room, turn, event) do
    Phoenix.PubSub.broadcast(
      Jidoka.PubSub,
      reply_progress_topic(owner, room),
      {:chat_reply_progress, room, turn, event}
    )
  end

  defp reply_progress_topic(owner, room), do: "chat_reply_progress:#{room}:#{owner}"

  defp operator_room_owner(caller, room_id) do
    with {:ok, "human:" <> owner} <- Rooms.principal(caller),
         {:ok, %{kind: :dm, owner: {:human, ^owner}, agents: [%{agent_id: "operator"}]}} <-
           Rooms.get(room_id, "human:" <> owner) do
      {:ok, owner}
    else
      _error -> {:error, :room_not_found}
    end
  end

  @doc false
  # Room writes reconcile immediately. The timer repairs missed changes and failed rooms.
  def runtime_child, do: {NativeRuntime, [reconcile_interval: 60_000]}

  @doc false
  def subscribe_reply_work, do: Replies.subscribe_available()

  @doc false
  def reply_work(:next), do: Replies.next()
  def reply_work(:next_retry_at), do: Replies.next_retry_at()
  def reply_work({:get, id}), do: Replies.get(id)
  def reply_work({:open?, room, agent}), do: Replies.open?(room, agent)
  def reply_work({:earlier?, work}), do: Replies.earlier?(work)
  def reply_work({:previous, work}), do: Replies.previous(work)
  def reply_work({:prepare, id, session, previous}), do: Replies.prepare(id, session, previous)
  def reply_work({:publish, work, outcome}), do: Replies.publish(work, outcome)
  def reply_work({:cancel, work}), do: Replies.cancel(work)
  def reply_work({:complete, work}), do: Replies.complete(work)
  def reply_work({:defer, work}), do: Replies.defer(work, :unknown)
  def reply_work({:defer, work, reason}), do: Replies.defer(work, reason)

  @doc false
  defdelegate recent_agent_sessions(agent_id), to: Replies, as: :recent_sessions

  @doc "Counts Chat reply work by processing state."
  defdelegate reply_work_counts(), to: Replies

  @doc "Lists metadata for recent, failed, or related Chat Turns."
  defdelegate inspect_reply_work(filter), to: Replies, as: :inspect_work

  @doc "Reads the timestamp of a published Chat reply."
  defdelegate reply_publication_time(turn_id), to: Replies, as: :publication_time

  @doc false
  defdelegate inspect_turn_message(turn_id, stage), to: Replies, as: :trace_message

  @doc false
  def record_turn_event(turn_id, stage, details, payload \\ nil, at \\ nil) do
    with :ok <-
           TurnEvents.record(
             turn_id,
             stage,
             at || System.system_time(:millisecond),
             details,
             payload
           ) do
      TurnEvents.notify(turn_id, stage)
    end
  end

  @doc false
  defdelegate turn_model_request(turn_id, event_id), to: TurnEvents, as: :model_request

  @doc false
  defdelegate turn_events(turn_id), to: TurnEvents, as: :list
  @doc false
  defdelegate turn_retry_reason(turn_id, retry_at), to: TurnEvents, as: :retry_reason
  @doc false
  defdelegate subscribe_turn_events(target), to: TurnEvents, as: :subscribe
  @doc false
  defdelegate unsubscribe_turn_events(target), to: TurnEvents, as: :unsubscribe

  @doc "Lists reply work with missing stored references."
  defdelegate reply_missing_references(), to: Replies, as: :missing_references

  @doc false
  defdelegate delete_agent_records(agent_id), to: Store, as: :destroy_for_agent

  @doc false
  @spec append_messages(term(), room_id(), [Message.t()]) :: :ok | {:error, atom()}
  def append_messages(owner, room_id, messages) when is_list(messages) do
    with {:ok, "human:" <> owner_id} <- Rooms.principal(owner),
         {:ok, %{owner_user_id: ^owner_id}} <- Rooms.access(room_id, "human:" <> owner_id),
         true <- Enum.all?(messages, &match?(%Message{room_id: ^room_id}, &1)) do
      Enum.reduce_while(messages, :ok, &append_message/2)
    else
      {:error, _reason} = error -> error
      false -> {:error, :invalid_room_messages}
      _invalid -> {:error, :room_not_found}
    end
  end

  def append_messages(_owner, _room_id, _messages), do: {:error, :invalid_room_messages}

  defp append_message(message, :ok) do
    case Storage.append_message(Domain, message) do
      {:ok, _message} -> {:cont, :ok}
      {:error, _reason} = error -> {:halt, error}
    end
  end
end
