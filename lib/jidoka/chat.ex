defmodule Jidoka.Chat do
  use Boundary,
    deps: [Jidoka.{Agents, Jido, Repo, Runtime, Sessions, Storage}],
    exports: [RecoveryCoordinator]

  @moduledoc """
  Owns Jidoka rooms while delegating room behavior and message values to Jido Chat.

  One room has one human owner and one or more Agent bindings. Each Agent
  binding owns a separate durable Jidoka Session.
  """

  alias Jido.Chat.Actor
  alias Jido.Chat.Runtime.Signal.Room.{Join, Message, Post, Posted}
  alias Jidoka.Chat.{AgentBinding, Storage, Store}
  alias Jidoka.Runtime

  @human_member "human"
  @max_room_agents 49
  @storage_resource Jidoka.Chat.Domain
  @transaction_resources [Jidoka.Chat.Room, AgentBinding]
  @session_transaction_resources [AgentBinding, Jidoka.Sessions.Session]
  @transaction_error_key {__MODULE__, :transaction_error}
  @allowed_create_keys [:id, :metadata, :title]
  @allowed_post_options [:idempotency_key, :jido, :mentions, :timeout]
  @allowed_prompt_options [:idempotency_key, :jido, :reply_metadata, :timeout]

  @doc false
  @spec delete_agent_records(String.t()) :: :ok | {:error, term()}
  defdelegate delete_agent_records(agent_id), to: Store, as: :destroy_for_agent

  @doc "Creates one room and its Agent bindings."
  def create_room(owner, agent_ids, attrs \\ %{}, opts \\ [])

  def create_room(owner, agent_ids, attrs, opts) do
    with {:ok, owner_id} <- owner_id(owner),
         {:ok, agent_ids} <- agent_ids(agent_ids),
         {:ok, attrs} <- create_attributes(attrs),
         :ok <- options(opts, [:jido]),
         {:ok, agents} <- load_agents(agent_ids),
         jido = runtime(opts),
         room = room_value(owner_id, attrs),
         {:ok, {room, bindings, members}} <- persist_room(room, agents, jido),
         :ok <- ensure_room_started(room.id, members, jido) do
      {:ok, room_view(room, bindings)}
    end
  end

  @doc "Returns one room when the caller owns it."
  def get_room(owner, room_id) do
    with {:ok, owner_id} <- owner_id(owner),
         {:ok, room} <- owned_room(owner_id, room_id),
         {:ok, bindings} <- Store.list_bindings(room.id) do
      {:ok, room_view(room, bindings)}
    end
  end

  @doc "Returns the ordered shared transcript for one owned room."
  def list_messages(owner, room_id, opts \\ []) do
    with {:ok, owner_id} <- owner_id(owner),
         {:ok, _room} <- owned_room(owner_id, room_id) do
      Storage.list_messages(@storage_resource, room_id, opts)
    end
  end

  @doc "Appends trusted history messages to one owned room."
  @spec append_messages(term(), String.t(), [Jido.Chat.Message.t()]) ::
          :ok | {:error, term()}
  def append_messages(owner, room_id, messages) when is_list(messages) do
    with {:ok, owner_id} <- owner_id(owner),
         {:ok, _room} <- owned_room(owner_id, room_id),
         :ok <- room_messages(room_id, messages) do
      Enum.reduce_while(messages, :ok, fn message, :ok ->
        case Storage.append_message(@storage_resource, message) do
          {:ok, _message} -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
      end)
    end
  end

  def append_messages(_owner, _room_id, _messages), do: {:error, :invalid_room_messages}

  @doc "Posts one human message and runs the selected room Agents."
  def post_message(owner, room_id, post, opts \\ []) do
    with {:ok, owner_id} <- owner_id(owner),
         :ok <- options(opts, @allowed_post_options),
         {:ok, room} <- owned_room(owner_id, room_id),
         :ok <- open_room(room),
         {:ok, bindings} <- Store.list_bindings(room.id) do
      serialize_room_post(owner_id, room, bindings, post, opts)
    end
  end

  defp serialize_room_post(owner_id, room, bindings, value, opts) do
    case :global.trans({{__MODULE__, :post_message, room.id}, self()}, fn ->
           post_selected_message(owner_id, room, bindings, value, opts)
         end) do
      :aborted -> {:error, :chat_storage_busy}
      result -> result
    end
  end

  defp post_selected_message(owner_id, room, bindings, value, opts) do
    with {:ok, post} <- post(value),
         post = origin_post(post, Actor.new(%{id: owner_id, kind: :human})),
         post = request_post(post, opts),
         {:ok, post_id} <- post_id(room.id, opts),
         {:ok, mentions} <- mention_refs(bindings, Keyword.get(opts, :mentions, [])),
         members = [@human_member | Enum.map(bindings, &participant_ref!/1)],
         :ok <- ensure_room_started(room.id, members, runtime(opts)),
         {:ok, message} <-
           post_to_room(room.id, @human_member, post, mentions, runtime(opts), post_id),
         {:ok, replies} <- run_agents(room, bindings, message, mentions, opts) do
      {:ok, %{message: message, replies: replies}}
    end
  end

  @doc "Runs one bound Agent with a private prompt and publishes its visible reply."
  def prompt_agent(owner, room_id, agent_id, prompt, opts \\ []) do
    with {:ok, owner_id} <- owner_id(owner),
         :ok <- options(opts, @allowed_prompt_options),
         true <- is_map(Keyword.get(opts, :reply_metadata, %{})),
         {:ok, prompt} <- prompt(prompt),
         {:ok, room} <- owned_room(owner_id, room_id),
         :ok <- open_room(room),
         {:ok, bindings} <- Store.list_bindings(room.id),
         %AgentBinding{} = binding <- Enum.find(bindings, &(&1.agent_id == agent_id)),
         members = [@human_member | Enum.map(bindings, &participant_ref!/1)],
         :ok <- ensure_room_started(room.id, members, runtime(opts)) do
      run_agent(room, binding, prompt, nil, opts)
    else
      false -> {:error, :invalid_chat_options}
      nil -> {:error, {:agent_not_in_room, agent_id}}
      {:error, _reason} = error -> error
    end
  end

  defp create_bindings(room_id, agents, jido) do
    policy = if length(agents) == 1, do: :always, else: :mentioned

    agents
    |> Enum.reduce_while({:ok, []}, fn agent, {:ok, bindings} ->
      with {:ok, ref} <- Jido.agent_address(jido, agent.id),
           attrs = %{
             id: "binding_#{Jido.Id.uuid7()}",
             room_id: room_id,
             agent_id: agent.id,
             participant_ref: Jido.Agent.Address.to_map!(ref),
             response_policy: policy,
             status: :active
           },
           {:ok, binding} <- Store.create_binding(attrs) do
        {:cont, {:ok, [binding | bindings]}}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, bindings} -> {:ok, Enum.reverse(bindings)}
      {:error, _reason} = error -> error
    end
  end

  defp persist_room(room, agents, jido) do
    requested_agent_ids = Enum.map(agents, & &1.id)

    transact(@transaction_resources, fn ->
      with {:ok, room} <- Storage.put_room(@storage_resource, room),
           :ok <- Store.validate_binding_set(room.id, requested_agent_ids),
           {:ok, bindings} <- create_bindings(room.id, agents, jido),
           members = [@human_member | Enum.map(bindings, &participant_ref!/1)],
           {:ok, ^members} <- Storage.put_members(@storage_resource, room.id, members) do
        {room, bindings, members}
      else
        {:error, reason} -> rollback(@transaction_resources, reason)
      end
    end)
  end

  defp ensure_room_started(room_id, members, jido) do
    with :ok <- Runtime.ensure_chat_room(room_id, Jidoka.Chat.LocalRoom, jido: jido),
         do: join_members(jido, room_id, members)
  end

  defp join_members(jido, room_id, members) do
    Enum.reduce_while(members, :ok, fn member, :ok ->
      signal = Join.new!(%{"member" => member})

      case Runtime.call_chat_room(room_id, signal,
             jido: jido,
             context: %{actor: @human_member}
           ) do
        {:ok, _result} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
        other -> {:halt, {:error, {:invalid_room_join, other}}}
      end
    end)
  end

  defp post_to_room(room_id, actor, post, mentions, jido, signal_id) do
    case Storage.get_message(@storage_resource, signal_id) do
      {:ok, nil} -> commit_post_to_room(room_id, actor, post, mentions, jido, signal_id)
      {:ok, message} -> compatible_room_message(message, room_id, post)
      {:error, _reason} = error -> error
    end
  end

  defp commit_post_to_room(room_id, actor, post, mentions, jido, signal_id) do
    with signal <-
           Post.new!(
             %{"post" => Jido.Chat.Post.to_map(post), "mentions" => mentions},
             id: signal_id
           ),
         {:ok, %{reply: %Jido.Signal{} = reply}} <-
           Runtime.call_chat_room(room_id, signal, jido: jido, context: %{actor: actor}),
         true <- reply.type == Posted.type(),
         true <- Jido.Signal.get_context(reply, "jidocausationid") == signal.id,
         {:ok, %{"message" => %Jido.Signal{} = fact}} <- Posted.validate_data(reply.data),
         true <- fact.id == signal.id,
         {:ok, data} <- Message.validate_data(fact.data),
         message = Jido.Chat.Message.from_map(data["message"]),
         {:ok, ^message} <- Storage.append_message(@storage_resource, message) do
      {:ok, message}
    else
      nil -> {:error, :room_message_not_committed}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_room_message}
    end
  end

  defp compatible_room_message(message, room_id, post) do
    if message.room_id == room_id and message.thread_id == post.thread_id and
         message.reply_to_id == post.reply_to_id and message.content == post.content and
         message.metadata == post.metadata,
       do: {:ok, message},
       else: {:error, :room_message_conflict}
  end

  defp run_agents(room, bindings, message, mentions, opts) do
    targets = selected_bindings(bindings, mentions)

    targets
    |> Enum.reduce_while({:ok, []}, fn binding, {:ok, replies} ->
      case run_agent(
             room,
             binding,
             Jido.Chat.Message.fallback_text(message),
             message.id,
             opts
           ) do
        {:ok, reply} -> {:cont, {:ok, [reply | replies]}}
        {:error, reason} -> {:halt, {:error, {:agent_reply_failed, binding.agent_id, reason}}}
      end
    end)
    |> case do
      {:ok, replies} -> {:ok, Enum.reverse(replies)}
      {:error, _reason} = error -> error
    end
  end

  defp run_agent(room, binding, prompt, reply_to_id, opts) do
    with {:ok, binding} <- ensure_session(room, binding),
         {:ok, request_key} <- request_key(room.id, binding.id, reply_to_id, opts),
         {:ok, actor} <- agent_actor(binding) do
      run_agent_request(room, binding, actor, prompt, reply_to_id, request_key, opts)
    end
  end

  defp run_agent_request(room, binding, actor, prompt, reply_to_id, request_key, opts) do
    handoff_opts = Keyword.take(opts, [:jido, :timeout])

    with {:ok, response} <-
           Jidoka.Sessions.send_message(
             binding.session_id,
             prompt,
             handoff: :chat,
             idempotency_key: request_key,
             timeout: Keyword.get(opts, :timeout, 180_000),
             input_visibility: input_visibility(reply_to_id),
             context:
               session_context(
                 room.id,
                 binding.id,
                 reply_to_id,
                 Keyword.get(opts, :reply_metadata, %{})
               )
           ),
         {:ok, text} <- assistant_text(response),
         reply =
           Jido.Chat.Post.text(text,
             reply_to_id: reply_to_id,
             metadata: reply_metadata(binding, actor, opts)
           ),
         {:ok, response} <-
           post_to_room(
             room.id,
             participant_ref!(binding),
             reply,
             [],
             runtime(opts),
             reply_id(binding.session_id, request_key)
           ),
         :ok <-
           Jidoka.Sessions.acknowledge_handoff(
             binding.session_id,
             request_key,
             handoff_opts
           ) do
      {:ok, response}
    else
      {:error, :assistant_message_not_found} = error ->
        with :ok <-
               Jidoka.Sessions.acknowledge_handoff(
                 binding.session_id,
                 request_key,
                 handoff_opts
               ),
             do: error

      {:error, _reason} = error ->
        error
    end
  end

  @doc false
  @spec recover_request(map(), keyword()) :: {:ok, Jido.Chat.Message.t()} | {:error, term()}
  def recover_request(request, opts \\ [])

  def recover_request(request, opts) when is_map(request) and is_list(opts) do
    with {:ok, context} <- recovery_context(request),
         {:ok, room} <- recovery_room(context.room_id),
         :ok <- open_room(room),
         {:ok, binding} <- Store.get_binding_for_update(context.binding_id),
         true <- binding.session_id == request.session_id,
         {:ok, bindings} <- Store.list_bindings(room.id),
         members = [@human_member | Enum.map(bindings, &participant_ref!/1)],
         :ok <- ensure_room_started(room.id, members, runtime(opts)),
         {:ok, response} <- Jidoka.Sessions.recover_request(request.id, opts),
         {:ok, actor} <- agent_actor(binding) do
      publish_recovered_response(request, context, room, binding, actor, response, opts)
    else
      false -> {:error, :session_agent_binding_changed}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_chat_recovery_request}
    end
  end

  def recover_request(_request, _opts), do: {:error, :invalid_chat_recovery_request}

  defp publish_recovered_response(request, context, room, binding, actor, response, opts) do
    with {:ok, text} <- assistant_text(response),
         reply =
           Jido.Chat.Post.text(text,
             reply_to_id: context.reply_to_id,
             metadata: recovery_reply_metadata(binding, actor, context.reply_metadata)
           ),
         {:ok, message} <-
           post_to_room(
             room.id,
             participant_ref!(binding),
             reply,
             [],
             runtime(opts),
             reply_id(request.session_id, request.idempotency_key)
           ),
         :ok <- Jidoka.Sessions.acknowledge_handoff(request.id, opts) do
      {:ok, message}
    else
      {:error, :assistant_message_not_found} = error ->
        with :ok <- Jidoka.Sessions.acknowledge_handoff(request.id, opts), do: error

      {:error, _reason} = error ->
        error
    end
  end

  defp ensure_session(room, %AgentBinding{} = binding) do
    :global.trans({{__MODULE__, :binding_session, binding.id}, self()}, fn ->
      transact(@session_transaction_resources, fn ->
        with {:ok, binding} <- Store.get_binding_for_update(binding.id),
             {:ok, binding} <- ensure_locked_session(room, binding) do
          binding
        else
          {:error, reason} -> rollback(@session_transaction_resources, reason)
        end
      end)
    end)
  end

  defp ensure_locked_session(room, %AgentBinding{session_id: session_id} = binding)
       when is_binary(session_id) do
    case Jidoka.Sessions.get(session_id) do
      {:ok, %{status: :open}} -> {:ok, binding}
      {:ok, _session} -> create_session(room, binding)
      {:error, :session_not_found} -> create_session(room, binding)
      {:error, _reason} = error -> error
    end
  end

  defp ensure_locked_session(room, %AgentBinding{} = binding), do: create_session(room, binding)

  defp create_session(room, binding) do
    with {:ok, session} <-
           Jidoka.Sessions.create(binding.agent_id,
             title: room.title,
             metadata: %{"chat_binding_id" => binding.id, "chat_room_id" => room.id}
           ),
         {:ok, binding} <- Store.put_session(binding, session.id) do
      {:ok, binding}
    end
  end

  defp assistant_text(response) do
    with entries when is_list(entries) <- response_field(response, :session_entries),
         {:ok, messages} <- Jidoka.Sessions.message_delta(entries),
         message when not is_nil(message) <-
           Enum.find(Enum.reverse(messages), &(&1.role == :assistant)),
         content when is_binary(content) <- Jidoka.Sessions.visible_text(message.payload) do
      {:ok, content}
    else
      _other -> {:error, :assistant_message_not_found}
    end
  end

  defp response_field(response, key) when is_map(response),
    do: Map.get(response, key, Map.get(response, Atom.to_string(key)))

  defp response_field(_response, _key), do: nil

  defp origin_post(post, actor) do
    metadata = Map.put(post.metadata, "jido_chat_origin", %{"actor" => Actor.to_map(actor)})
    %{post | metadata: metadata}
  end

  defp request_post(post, opts) do
    case Keyword.get(opts, :idempotency_key) do
      nil ->
        post

      key ->
        request = %{
          "idempotency_key" => key,
          "mentions" => opts |> Keyword.get(:mentions, []) |> Enum.sort()
        }

        %{post | metadata: Map.put(post.metadata, "jidoka_chat_request", request)}
    end
  end

  defp session_context(room_id, binding_id, room_message_id, reply_metadata) do
    %{
      jidoka_chat_binding_id: binding_id,
      jidoka_chat_room_id: room_id,
      jidoka_chat_room_message_id: room_message_id,
      jidoka_chat_reply_metadata: reply_metadata
    }
  end

  defp input_visibility(nil), do: :internal
  defp input_visibility(_room_message_id), do: :visible

  defp agent_actor(binding) do
    with {:ok, agent} <- agent_client().get(binding.agent_id),
         name when is_binary(name) <- Map.get(agent, :name) do
      {:ok, Actor.new(%{id: binding.agent_id, kind: :agent, display_name: name})}
    else
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_agent_identity}
    end
  end

  defp reply_metadata(binding, actor, opts) do
    recovery_reply_metadata(binding, actor, Keyword.get(opts, :reply_metadata, %{}))
  end

  defp recovery_reply_metadata(binding, actor, custom_metadata) do
    Map.merge(
      %{
        "jidoka" => %{
          "agent_id" => binding.agent_id,
          "binding_id" => binding.id,
          "session_id" => binding.session_id
        }
      },
      custom_metadata
    )
    |> Map.put("jido_chat_origin", %{"actor" => Actor.to_map(actor)})
  end

  defp selected_bindings([binding], _mentions), do: [binding]

  defp selected_bindings(bindings, mentions) do
    mentioned = MapSet.new(mentions)

    Enum.filter(bindings, fn binding ->
      binding.response_policy == :always or
        (binding.response_policy == :mentioned and
           MapSet.member?(mentioned, participant_ref!(binding)))
    end)
  end

  defp mention_refs(bindings, agent_ids) when is_list(agent_ids) do
    by_id = Map.new(bindings, &{&1.agent_id, &1})

    agent_ids
    |> Enum.reduce_while({:ok, []}, fn agent_id, {:ok, refs} ->
      case Map.get(by_id, agent_id) do
        nil -> {:halt, {:error, {:agent_not_in_room, agent_id}}}
        binding -> {:cont, {:ok, [participant_ref!(binding) | refs]}}
      end
    end)
    |> case do
      {:ok, refs} -> {:ok, refs |> Enum.reverse() |> Enum.uniq()}
      {:error, _reason} = error -> error
    end
  end

  defp mention_refs(_bindings, _agent_ids), do: {:error, :invalid_mentions}

  defp participant_ref!(binding), do: Jido.Agent.Address.from_map!(binding.participant_ref)

  defp owned_room(owner_id, room_id) when is_binary(room_id) do
    case Storage.get_room(@storage_resource, room_id) do
      {:ok, %{owner_user_id: ^owner_id} = room} -> {:ok, room}
      {:ok, nil} -> {:error, :room_not_found}
      {:ok, _room} -> {:error, :room_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp owned_room(_owner_id, _room_id), do: {:error, :room_not_found}

  defp open_room(%{status: :open}), do: :ok
  defp open_room(_room), do: {:error, :room_closed}

  defp room_value(owner_id, attrs) do
    %{
      id: Map.get(attrs, :id, "room_#{Jido.Id.uuid7()}"),
      owner_user_id: owner_id,
      title: Map.get(attrs, :title, "New room"),
      status: :open,
      metadata: Map.get(attrs, :metadata, %{})
    }
  end

  defp room_view(room, bindings) do
    Map.put(
      room,
      :agents,
      Enum.map(bindings, fn binding ->
        %{
          agent_id: binding.agent_id,
          response_policy: binding.response_policy,
          session_id: binding.session_id,
          status: binding.status
        }
      end)
    )
  end

  defp load_agents(agent_ids) do
    agent_ids
    |> Enum.reduce_while({:ok, []}, fn agent_id, {:ok, agents} ->
      case agent_client().get(agent_id) do
        {:ok, agent} ->
          if Enum.any?(agent.derived.operations, &ai_operation?/1),
            do: {:cont, {:ok, [agent | agents]}},
            else: {:halt, {:error, {:agent_has_no_ai_session, agent_id}}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, agents} -> {:ok, Enum.reverse(agents)}
      {:error, _reason} = error -> error
    end
  end

  defp ai_operation?(%{"signal_type" => "jido.ai.request"}), do: true
  defp ai_operation?(_operation), do: false

  defp post(%Jido.Chat.Post{} = post), do: {:ok, post}

  defp post(text) when is_binary(text) do
    case String.trim(text) do
      "" -> {:error, :empty_room_message}
      value -> {:ok, Jido.Chat.Post.text(value)}
    end
  end

  defp post(_post), do: {:error, :invalid_room_message}

  defp prompt(value) when is_binary(value) do
    case String.trim(value) do
      "" -> {:error, :empty_agent_prompt}
      prompt -> {:ok, prompt}
    end
  end

  defp prompt(_value), do: {:error, :invalid_agent_prompt}

  defp owner_id(%{id: id}) when is_binary(id) and id != "", do: {:ok, id}
  defp owner_id(id) when is_binary(id) and id != "", do: {:ok, id}
  defp owner_id(_owner), do: {:error, :invalid_room_owner}

  defp agent_ids(values) when is_list(values) and values != [] do
    if Enum.all?(values, &(is_binary(&1) and &1 != "")) and
         length(values) == length(Enum.uniq(values)) and length(values) <= @max_room_agents,
       do: {:ok, values},
       else: {:error, :invalid_room_agents}
  end

  defp agent_ids(_values), do: {:error, :invalid_room_agents}

  defp create_attributes(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs),
      do: create_attributes(Map.new(attrs)),
      else: {:error, :invalid_room}
  end

  defp create_attributes(attrs) when is_map(attrs) and not is_struct(attrs) do
    if Enum.all?(Map.keys(attrs), &(&1 in @allowed_create_keys)) and
         is_binary(Map.get(attrs, :title, "New room")) and is_map(Map.get(attrs, :metadata, %{})) do
      {:ok, attrs}
    else
      {:error, :invalid_room}
    end
  end

  defp create_attributes(_attrs), do: {:error, :invalid_room}

  defp room_messages(room_id, messages) do
    if Enum.all?(messages, &match?(%Jido.Chat.Message{room_id: ^room_id}, &1)),
      do: :ok,
      else: {:error, :invalid_room_messages}
  end

  defp options(opts, allowed) do
    if is_list(opts) and Keyword.keyword?(opts) and Keyword.keys(opts) -- allowed == [] and
         valid_idempotency_key?(Keyword.get(opts, :idempotency_key)),
       do: :ok,
       else: {:error, :invalid_chat_options}
  end

  defp valid_idempotency_key?(nil), do: true

  defp valid_idempotency_key?(key),
    do: is_binary(key) and byte_size(key) in 1..160

  defp post_id(room_id, opts) do
    case Keyword.get(opts, :idempotency_key) do
      nil -> {:ok, Jido.Id.uuid7()}
      key -> {:ok, deterministic_id("chat-post:#{room_id}:#{key}")}
    end
  end

  defp request_key(room_id, binding_id, reply_to_id, opts) do
    client_key = Keyword.get(opts, :idempotency_key)

    key =
      case {reply_to_id, client_key} do
        {reply_to_id, _key} when is_binary(reply_to_id) ->
          "chat-message:#{reply_to_id}:#{binding_id}"

        {nil, key} when is_binary(key) ->
          "chat-prompt:#{room_id}:#{binding_id}:#{key}"

        {nil, nil} ->
          "chat-prompt:#{room_id}:#{binding_id}:#{Jido.Id.uuid7()}"
      end

    if byte_size(key) <= 255,
      do: {:ok, key},
      else: {:ok, "chat:" <> deterministic_id(key)}
  end

  defp reply_id(session_id, request_key),
    do: deterministic_id("chat-reply:#{session_id}:#{request_key}")

  defp deterministic_id(value), do: :sha256 |> :crypto.hash(value) |> Jido.Id.uuid8()

  defp recovery_context(request) do
    context = request.caller_context

    values = %{
      binding_id: Map.get(context, "jidoka_chat_binding_id"),
      room_id: Map.get(context, "jidoka_chat_room_id"),
      reply_to_id: Map.get(context, "jidoka_chat_room_message_id"),
      reply_metadata: Map.get(context, "jidoka_chat_reply_metadata", %{})
    }

    if is_binary(values.binding_id) and is_binary(values.room_id) and
         (is_nil(values.reply_to_id) or is_binary(values.reply_to_id)) and
         is_map(values.reply_metadata),
       do: {:ok, values},
       else: {:error, :invalid_chat_recovery_request}
  end

  defp recovery_room(room_id) do
    case Storage.get_room(@storage_resource, room_id) do
      {:ok, nil} -> {:error, :room_not_found}
      {:ok, room} -> {:ok, room}
      {:error, _reason} = error -> error
    end
  end

  defp runtime(opts), do: Keyword.get(opts, :jido, Jidoka.Chat.Runtime.jido())

  defp transact(resources, operation) do
    Process.delete(@transaction_error_key)
    result = Ash.transact(resources, operation, timeout: 15_000)
    original_error = Process.delete(@transaction_error_key)

    case result do
      {:ok, value} -> {:ok, value}
      {:error, _reason} when not is_nil(original_error) -> {:error, original_error}
      {:error, _reason} -> {:error, :chat_storage_error}
    end
  rescue
    _exception -> {:error, :chat_storage_error}
  after
    Process.delete(@transaction_error_key)
  end

  defp rollback(resources, reason) do
    Process.put(@transaction_error_key, reason)
    Ash.DataLayer.rollback(resources, reason)
  end

  defp agent_client do
    Application.get_env(:jidoka, :chat_agent_client, Jidoka.Agents)
  end
end
