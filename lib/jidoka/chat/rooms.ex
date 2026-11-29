defmodule Jidoka.Chat.Rooms do
  @moduledoc false

  require Ash.Query

  alias Jidoka.Chat.{AgentBinding, Domain, Membership, Room, RoomMessage, RoomSettings}
  alias Jido.Chat.Runtime.Room.Record

  @opts [domain: Domain, authorize?: false]
  @capacity 50
  @definition_key "jidoka/conversation"
  @target Application.compile_env(:jidoka, [:storage, :target], :server)
  @lock if(@target == :server, do: [lock: "FOR UPDATE"], else: [])

  @doc "Normalizes a principal for room operations."
  def principal({kind, id}) when kind in [:human, :agent] and is_binary(id) do
    limit = if kind == :agent, do: 64, else: 36

    if byte_size(id) in 1..limit and String.valid?(id) and String.trim(id) == id and
         not String.contains?(id, <<0>>),
       do: {:ok, Atom.to_string(kind) <> ":" <> id},
       else: {:error, :invalid_chat_principal}
  end

  def principal(%{id: id}), do: principal({:human, id})
  def principal(id) when is_binary(id), do: principal({:human, id})
  def principal(_value), do: {:error, :invalid_chat_principal}

  @doc "Reads the stored identity of a conversation."
  def identity("human:" <> id), do: {:human, id}
  def identity("agent:" <> id), do: {:agent, id}

  @doc "Creates a room with its initial membership."
  def create(kind, caller, participants, attrs) when is_list(participants) and is_map(attrs) do
    with {:ok, caller_key} <- principal(caller),
         {:ok, keys} <- participant_keys(participants),
         {:ok, keys} <- validate_set(kind, caller_key, keys),
         :ok <- allow_targets(caller_key, keys),
         {:ok, config} <- configuration(kind, attrs) do
      id = room_id(kind, keys)

      case transact(id, fn -> insert_room(id, kind, caller_key, keys, config) end) do
        {:error, :chat_storage_error} when kind == :dm -> existing_dm(caller_key, id, keys)
        result -> result
      end
    end
  end

  def create(_kind, _caller, _participants, _attrs), do: {:error, :invalid_room}

  @doc "Opens or creates a conversation."
  def start_conversation(caller, agent_id, retry_key) do
    with {:ok, owner} <- principal(caller),
         {:ok, target} when target != owner <- principal({:agent, agent_id}),
         {:ok, config} <- configuration(:dm, %{}) do
      id = conversation_id(owner, agent_id, retry_key)
      keys = Enum.sort([owner, target])
      config = Map.put(config, :target_agent_id, agent_id)

      transact(id, fn -> insert_room(id, :dm, owner, keys, config) end)
    else
      {:ok, _same_principal} -> {:error, :invalid_room}
      {:error, _reason} = error -> error
    end
  end

  defp conversation_id(_owner, _agent_id, nil), do: "room_" <> Jido.Id.uuid7()

  defp conversation_id(owner, agent_id, retry_key) do
    hash = :crypto.hash(:sha256, Jason.encode!([1, owner, agent_id, retry_key]))
    "room_conversation_" <> Base.url_encode64(hash, padding: false)
  end

  @doc "Gets the conversation for the specified principal and Agent."
  def conversation(id, key, agent_id, opts \\ []) do
    with {:ok, room} <- fetch_room(id, opts),
         {:ok,
          %RoomSettings{
            kind: :dm,
            owner_key: ^key,
            participants: %{"target_agent_id" => ^agent_id}
          } = settings} <-
           settings(id),
         :ok <- authorize(room, settings, key) do
      {:ok, room}
    else
      {:ok, _settings} -> {:error, :room_not_found}
      {:error, _reason} = error -> error
    end
  end

  @doc "Gets a room that the principal has access to."
  def get(id, key) do
    with {:ok, room} <- fetch_room(id),
         {:ok, settings} <- settings(room.id),
         :ok <- authorize(room, settings, key) do
      view(room, settings)
    end
  end

  @doc "Checks a principal's access to the room."
  def access(id, key) do
    with {:ok, room} <- fetch_room(id),
         {:ok, settings} <- settings(room.id),
         :ok <- authorize(room, settings, key) do
      {:ok, room}
    end
  end

  @doc "Lists the rooms available to a principal."
  def list(key, opts) do
    with {:ok, limit, after_id, agent} <- list_options(opts),
         {:ok, memberships} <- member_rooms(key, after_id, limit, agent),
         {:ok, legacy} <- list_legacy_rooms(key, after_id, limit, agent) do
      memberships
      |> Enum.map(& &1.room)
      |> Kernel.++(legacy)
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.id)
      |> Enum.take(limit + 1)
      |> room_page(limit, key, agent)
    end
  end

  @doc "Applies a room membership change."
  def change(id, caller, target, operation) do
    with {:ok, caller_key} <- principal(caller),
         {:ok, target_key} <- principal(target) do
      transact(id, fn ->
        with {:ok, room} <- fetch_room(id, @lock),
             {:ok, settings} <- settings(id),
             :ok <- editable_membership(room, settings, caller_key),
             :ok <- allow_change(room, settings, caller_key, target_key, operation),
             {:ok, existing} <- membership(id, target_key),
             :ok <- change_membership(id, settings, existing, target_key, operation) do
          view(room, settings)
        end
      end)
    end
  end

  @doc "Changes a room's settings."
  def configure(id, caller, revision, attrs) when is_integer(revision) and is_map(attrs) do
    with {:ok, caller_key} <- principal(caller) do
      transact(id, fn ->
        with {:ok, room} <- fetch_room(id, @lock),
             {:ok, %RoomSettings{owner_key: ^caller_key} = settings} <- settings(id),
             :ok <- check_revision(settings, revision),
             {:ok, config} <-
               configuration(settings.kind, attrs, room.title, settings.access, room.status),
             {:ok, room} <- update(room, %{title: config.title, status: config.status}),
             {:ok, settings} <- update(settings, %{access: config.access, revision: revision + 1}) do
          view(room, settings)
        else
          {:ok, _other} -> {:error, :room_not_found}
          {:error, _reason} = error -> error
        end
      end)
    end
  end

  def configure(_id, _caller, _revision, _attrs), do: {:error, :invalid_room}

  @doc "Runs a room operation in a repository transaction."
  def transact(id, operation) when is_binary(id) do
    token = make_ref()

    try do
      result =
        :global.trans({{__MODULE__, id}, self()}, fn ->
          Ash.transact([Room], fn ->
            case operation.() do
              {:error, reason} = error ->
                Process.put(token, reason)
                error

              success ->
                success
            end
          end)
        end)

      case result do
        {:ok, {:ok, _value} = success} -> success
        _other -> {:error, Process.get(token, :chat_storage_error)}
      end
    after
      Process.delete(token)
    end
  end

  def transact(_id, _operation), do: {:error, :room_not_found}

  @doc "Locks the room before a principal posts."
  def lock_for_post(id, key) do
    with {:ok, %{status: :open} = room} <- fetch_room(id, @lock),
         {:ok, settings} <- settings(id),
         :ok <- authorize(room, settings, key) do
      {:ok, room}
    else
      {:ok, _closed} -> {:error, :room_not_found}
      {:error, _reason} = error -> error
    end
  end

  @doc "Locks the room before a principal prompts an Agent."
  def lock_for_prompt(id, key, agent_id) do
    case conversation(id, key, agent_id, @lock) do
      {:ok, %{status: :open}} = result -> result
      {:ok, _closed} -> {:error, :room_not_found}
      {:error, _reason} = error -> error
    end
  end

  @doc "Lists the active members of a room."
  def active_members(id) do
    Membership
    |> Ash.Query.filter(room_id == ^id and active)
    |> Ash.Query.sort(:principal_key)
    |> read()
  end

  defp insert_room(id, kind, caller, keys, config) do
    with {:ok, existing} <- settings(id) do
      case existing do
        nil -> insert_new_room(id, kind, caller, keys, config)
        %RoomSettings{} -> existing_dm(caller, id, keys)
      end
    end
  end

  defp insert_new_room(id, kind, caller, keys, config) do
    # The typed owner key is authoritative for managed rooms.
    owner =
      case identity(caller) do
        {:human, id} -> id
        {:agent, _id} -> "agent-only"
      end

    with {:ok, room} <-
           insert(Room, %{
             id: id,
             owner_user_id: owner,
             title: config.title,
             status: config.status
           }),
         {:ok, settings} <-
           insert(RoomSettings, %{
             room_id: id,
             kind: kind,
             owner_key: caller,
             access: config.access,
             participants: stored_participants(kind, keys, config),
             definition_key: @definition_key
           }),
         :ok <- insert_members(settings, keys) do
      view(room, settings)
    end
  end

  defp stored_participants(:dm, keys, %{target_agent_id: agent_id}),
    do: %{"keys" => keys, "target_agent_id" => agent_id}

  defp stored_participants(:dm, keys, _config), do: %{"keys" => keys}
  defp stored_participants(:group, _keys, _config), do: %{}

  defp existing_dm(caller, id, keys) do
    with {:ok, %RoomSettings{kind: :dm, participants: %{"keys" => ^keys}}} <- settings(id) do
      get(id, caller)
    else
      _other -> {:error, :chat_storage_error}
    end
  end

  defp insert_members(settings, keys) do
    Enum.reduce_while(keys, :ok, fn key, :ok ->
      policy = default_policy(settings.kind, keys, key)

      case insert(Membership, %{
             room_id: settings.room_id,
             principal_key: key,
             response_policy: policy
           }) do
        {:ok, _member} -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp authorize(room, nil, "human:" <> id) when room.owner_user_id == id, do: :ok

  defp authorize(room, nil, "agent:" <> id) do
    case Jidoka.Chat.Store.active_agent?(room.id, id) do
      {:ok, true} -> :ok
      {:ok, false} -> {:error, :room_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp authorize(room, %RoomSettings{}, key) do
    case membership(room.id, key) do
      {:ok, %Membership{active: true}} -> :ok
      {:ok, _other} -> {:error, :room_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp authorize(_room, _settings, _key), do: {:error, :room_not_found}

  defp editable_membership(_room, %RoomSettings{kind: :group}, _caller), do: :ok

  defp editable_membership(room, settings, caller) do
    with :ok <- authorize(room, settings, caller), do: {:error, :membership_fixed}
  end

  defp allow_change(%Room{status: :open}, settings, caller, target, {:join, policy})
       when policy in [:manual, :mentioned, :always, nil] do
    cond do
      caller == settings.owner_key -> allow_targets(caller, [target])
      caller == target and settings.access == :open and is_nil(policy) -> :ok
      true -> {:error, :room_not_found}
    end
  end

  defp allow_change(_room, settings, caller, target, :leave)
       when target != settings.owner_key and (caller == target or caller == settings.owner_key),
       do: :ok

  defp allow_change(_room, _settings, _caller, _target, _operation),
    do: {:error, :room_not_found}

  defp allow_targets("human:" <> _id, _targets), do: :ok

  defp allow_targets("agent:" <> _id = caller, targets) do
    # An active shared room is the current installation's grant for an Agent
    # to invite that participant to a different conversation.
    Enum.reduce_while(List.delete(targets, caller), :ok, fn target, :ok ->
      query =
        Membership
        |> Ash.Query.filter(
          principal_key == ^caller and active and
            exists(room.memberships, principal_key == ^target and active)
        )

      case Ash.exists(query, @opts) do
        {:ok, true} -> {:cont, :ok}
        {:ok, false} -> {:halt, {:error, :participant_not_granted}}
        {:error, _reason} -> {:halt, {:error, :chat_storage_error}}
      end
    end)
  end

  defp change_membership(_id, _settings, nil, _key, :leave), do: :ok

  defp change_membership(_id, _settings, member, _key, :leave) do
    with {:ok, _member} <- update(member, %{active: false}), do: :ok
  end

  defp change_membership(id, settings, existing, key, {:join, policy}) do
    if match?(%Membership{active: true}, existing) do
      if is_nil(policy), do: :ok, else: update_member_policy(existing, key, policy)
    else
      with {:ok, members} <- active_members(id),
           true <- length(members) < @capacity do
        policy = policy || default_policy(settings.kind, [], key)
        activate_member(existing, id, key, policy)
      else
        false -> {:error, :room_full}
        {:error, _reason} = error -> error
      end
    end
  end

  defp update_member_policy(member, key, policy) do
    with {:ok, _member} <- update(member, %{response_policy: human_policy(key, policy)}), do: :ok
  end

  defp activate_member(nil, id, key, policy) do
    with {:ok, _member} <-
           insert(Membership, %{
             room_id: id,
             principal_key: key,
             response_policy: human_policy(key, policy)
           }),
         do: :ok
  end

  defp activate_member(member, _id, key, policy) do
    with {:ok, _member} <-
           update(member, %{active: true, response_policy: human_policy(key, policy)}),
         do: :ok
  end

  defp human_policy("human:" <> _id, _policy), do: :manual
  defp human_policy(_key, policy), do: policy

  defp default_policy(_kind, _keys, "human:" <> _id), do: :manual
  defp default_policy(:dm, ["agent:" <> _, "human:" <> _], _key), do: :always
  defp default_policy(_kind, _keys, _key), do: :mentioned

  defp validate_set(:dm, caller, keys) when length(keys) in 2..4 do
    if caller in keys, do: {:ok, keys}, else: {:error, :caller_must_participate}
  end

  defp validate_set(:dm, _caller, _keys), do: {:error, :invalid_dm_size}

  defp validate_set(:group, caller, keys) do
    keys = Enum.sort(Enum.uniq([caller | keys]))
    if length(keys) <= @capacity, do: {:ok, keys}, else: {:error, :room_full}
  end

  defp participant_keys(values) when length(values) <= @capacity do
    Enum.reduce_while(values, {:ok, []}, fn value, {:ok, keys} ->
      case principal(value) do
        {:ok, key} -> {:cont, {:ok, [key | keys]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, keys} -> {:ok, keys |> Enum.uniq() |> Enum.sort()}
      error -> error
    end
  end

  defp participant_keys(_values), do: {:error, :room_full}

  defp configuration(
         kind,
         attrs,
         default_title \\ nil,
         default_access \\ :invite_only,
         default_status \\ :open
       ) do
    title =
      Map.get(
        attrs,
        :title,
        default_title || if(kind == :dm, do: "Direct message", else: "New room")
      )

    access = Map.get(attrs, :access, default_access)
    status = Map.get(attrs, :status, default_status)
    runtime_kind = if kind == :dm, do: :direct, else: :group

    with true <- Map.keys(attrs) -- [:title, :access, :status] == [],
         true <- is_binary(title) and byte_size(title) in 1..200 and String.valid?(title),
         true <- String.trim(title) != "" and not String.contains?(title, <<0>>),
         true <- access in [:invite_only, :open] and (kind != :dm or access == :invite_only),
         true <- status in [:open, :closed],
         {:ok, _record} <- Record.new(%{kind: runtime_kind, name: title}) do
      {:ok, %{title: title, access: access, status: status}}
    else
      _invalid -> {:error, :invalid_room}
    end
  end

  defp check_revision(%RoomSettings{revision: version}, version), do: :ok
  defp check_revision(_settings, _version), do: {:error, :revision_conflict}

  defp room_id(:group, _keys), do: "room_" <> Jido.Id.uuid7()

  defp room_id(:dm, keys) do
    digest = :crypto.hash(:sha256, Jason.encode!([1, keys]))
    "room_dm_" <> Base.url_encode64(digest, padding: false)
  end

  defp fetch_room(id, opts \\ [])

  defp fetch_room(id, opts) when is_binary(id) and byte_size(id) in 1..255 do
    case Ash.get(Room, id, [not_found_error?: false] ++ opts ++ @opts) do
      {:ok, %Room{} = room} -> {:ok, room}
      {:ok, nil} -> {:error, :room_not_found}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  end

  defp fetch_room(_id, _opts), do: {:error, :room_not_found}

  defp settings(id) do
    Ash.get(RoomSettings, id, [not_found_error?: false] ++ @opts)
    |> result()
  end

  defp membership(id, key) do
    Ash.get(Membership, %{room_id: id, principal_key: key}, [not_found_error?: false] ++ @opts)
    |> result()
  end

  defp view(room, %RoomSettings{} = settings) do
    with {:ok, members} <- active_members(room.id) do
      participants = Enum.map(members, &member_view/1)

      {:ok,
       Map.merge(base_view(room), %{
         kind: settings.kind,
         direct_agent_id: direct_agent_id(settings),
         prompt_agent_id: settings.participants["target_agent_id"],
         private_chat: private_chat(settings),
         owner: identity(settings.owner_key),
         access: settings.access,
         revision: settings.revision,
         definition_key: settings.definition_key,
         owner_user_id: human_owner(settings.owner_key),
         participants: participants,
         agents: Enum.filter(participants, &Map.has_key?(&1, :agent_id))
       })}
    end
  end

  defp view(room, nil) do
    with {:ok, bindings} <- Jidoka.Chat.Store.list_bindings(room.id) do
      agents = Enum.map(bindings, &Map.take(&1, [:agent_id, :status, :response_policy]))
      {:ok, Map.merge(base_view(room), %{kind: :legacy, agents: agents})}
    end
  end

  defp direct_agent_id(%RoomSettings{
         kind: :dm,
         participants: %{"keys" => ["agent:" <> id, "human:" <> _]} = participants
       })
       when not is_map_key(participants, "target_agent_id"),
       do: id

  defp direct_agent_id(_settings), do: nil

  defp private_chat(%RoomSettings{
         kind: :dm,
         owner_key: "human:" <> _ = owner,
         participants: %{"keys" => ["agent:" <> agent, owner]} = participants
       }) do
    kind = if Map.has_key?(participants, "target_agent_id"), do: :separate, else: :main
    %{agent_id: agent, kind: kind}
  end

  defp private_chat(_settings), do: nil

  defp base_view(room),
    do: Map.take(room, [:id, :title, :owner_user_id, :status, :metadata, :inserted_at])

  defp human_owner("human:" <> id), do: id
  defp human_owner(_key), do: nil

  defp member_view(member) do
    principal = identity(member.principal_key)
    view = %{principal: principal, response_policy: member.response_policy, status: :active}

    case principal do
      {:agent, id} -> Map.put(view, :agent_id, id)
      {:human, _id} -> view
    end
  end

  defp list_options(opts) do
    if Keyword.keyword?(opts) and Keyword.keys(opts) -- [:limit, :after, :agent_id] == [] do
      limit = Keyword.get(opts, :limit, 25)
      after_id = Keyword.get(opts, :after, "")

      if is_integer(limit) and limit in 1..50 and is_binary(after_id) and
           byte_size(after_id) <= 255 do
        case Keyword.fetch(opts, :agent_id) do
          :error ->
            {:ok, limit, after_id, nil}

          {:ok, agent_id} ->
            case principal({:agent, agent_id}) do
              {:ok, agent} -> {:ok, limit, after_id, agent}
              {:error, _reason} -> {:error, :invalid_room_query}
            end
        end
      else
        {:error, :invalid_room_query}
      end
    else
      {:error, :invalid_room_query}
    end
  end

  defp member_rooms(key, after_id, limit, agent) do
    Membership
    |> Ash.Query.filter(principal_key == ^key and active and room_id > ^after_id)
    |> filter_agent_chats(key, agent)
    |> Ash.Query.sort(:room_id)
    |> Ash.Query.limit(limit + 1)
    |> Ash.Query.load(:room)
    |> read()
  end

  defp filter_agent_chats(query, _key, nil), do: query

  defp filter_agent_chats(query, "human:" <> _ = owner, agent) do
    Ash.Query.filter(
      query,
      room.settings.kind == :dm and room.settings.owner_key == ^owner and
        exists(room.memberships, principal_key == ^agent and active) and
        not exists(room.memberships, principal_key != ^owner and principal_key != ^agent)
    )
  end

  defp filter_agent_chats(query, _key, _agent), do: Ash.Query.filter(query, false)

  defp list_legacy_rooms(key, after_id, limit, nil), do: legacy_rooms(key, after_id, limit)
  defp list_legacy_rooms(_key, _after_id, _limit, _agent), do: {:ok, []}

  defp legacy_rooms("human:" <> id, after_id, limit) do
    Room
    |> Ash.Query.filter(owner_user_id == ^id and id > ^after_id and is_nil(settings.room_id))
    |> Ash.Query.sort(:id)
    |> Ash.Query.limit(limit + 1)
    |> read()
  end

  defp legacy_rooms("agent:" <> id, after_id, limit) do
    AgentBinding
    |> Ash.Query.filter(agent_id == ^id and status == :active and room_id > ^after_id)
    |> Ash.Query.sort(:room_id)
    |> Ash.Query.limit(limit + 1)
    |> Ash.Query.load(:room)
    |> read()
    |> case do
      {:ok, bindings} -> {:ok, Enum.map(bindings, & &1.room)}
      error -> error
    end
  end

  defp room_page(rooms, limit, key, agent) do
    {page, remaining} = Enum.split(rooms, limit)

    page
    |> Enum.reduce_while({:ok, []}, fn room, {:ok, views} ->
      with {:ok, settings} <- settings(room.id),
           :ok <- authorize(room, settings, key),
           {:ok, view} <- view(room, settings) do
        {:cont, {:ok, [view | views]}}
      else
        {:error, :room_not_found} -> {:cont, {:ok, views}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, views} ->
        next = if remaining != [], do: List.last(page).id

        {:ok, %{rooms: Enum.reverse(views), next: next}}
        |> add_chat_previews(key, agent)

      error ->
        error
    end
  end

  defp add_chat_previews(result, _owner, nil), do: result

  defp add_chat_previews({:ok, page}, owner, _agent) do
    rooms = Enum.map(page.rooms, &add_chat_preview(&1, owner))
    {:ok, %{page | rooms: rooms}}
  end

  defp add_chat_preview(
         %{id: id, title: "Direct message", private_chat: %{kind: :separate}} = room,
         owner
       ) do
    query =
      RoomMessage
      |> Ash.Query.filter(room_id == ^id and author_key == ^owner and search_text != "")
      |> Ash.Query.select([:search_text])
      |> Ash.Query.sort(:sequence)
      |> Ash.Query.limit(1)

    case read(query) do
      {:ok, [%{search_text: text}]} ->
        preview = text |> String.split() |> Enum.join(" ") |> String.slice(0, 72)
        Map.put(room, :preview, preview)

      _empty_or_unavailable ->
        room
    end
  end

  defp add_chat_preview(room, _owner), do: room

  defp read(query), do: result(Ash.read(query, @opts))

  defp insert(resource, attrs),
    do: result(Ash.create(resource, attrs, [action: :create] ++ @opts))

  defp update(record, attrs), do: result(Ash.update(record, attrs, [action: :update] ++ @opts))
  defp result({:ok, _value} = result), do: result
  defp result({:error, _reason}), do: {:error, :chat_storage_error}
end
