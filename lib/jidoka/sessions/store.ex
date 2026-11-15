defmodule Jidoka.Sessions.Store do
  @moduledoc """
  Closed persistence boundary for durable AI Sessions and Messages.

  Ash Resources and adapter errors do not leave this module.
  """

  require Ash.Query

  alias Jidoka.Sessions.{AgentBoundary, Domain, Message, Session, SessionRequest, ThreadCodec}

  @resources [Message, Session, SessionRequest]
  @storage Application.compile_env!(:jidoka, :storage)
  @read_lock if(@storage.target == :server, do: [lock: "FOR UPDATE"], else: [])
  @storage_error :session_storage_error
  @transaction_error_key {__MODULE__, :transaction_error}
  @default_list_limit 50
  @maximum_list_limit 100

  @doc "Creates one durable Session."
  @spec create(AgentBoundary.t(), map()) :: {:ok, map()} | {:error, term()}
  def create(boundary, attrs \\ %{})

  def create(%AgentBoundary{} = boundary, attrs) when is_map(attrs) do
    with {:ok, record} <- create_session(boundary, attrs),
         do: {:ok, public_session(record, [])}
  rescue
    _exception -> {:error, @storage_error}
  end

  def create(_boundary, _attrs), do: {:error, :invalid_session}

  @doc "Lists one bounded page of an Agent's Sessions in recent activity order."
  @spec list(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  def list(agent_id, opts \\ [])

  def list(agent_id, opts) when is_binary(agent_id) and is_list(opts) do
    with {:ok, pagination} <- pagination(opts),
         {:ok, sessions} <- session_records(agent_id, pagination) do
      load_public_sessions(sessions)
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def list(agent_id, _opts) when not is_binary(agent_id), do: {:error, :invalid_agent_id}
  def list(_agent_id, _opts), do: {:error, :invalid_session_options}

  @doc "Lists one bounded page of Session summaries without Messages."
  @spec list_summaries(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  def list_summaries(agent_id, opts \\ [])

  def list_summaries(agent_id, opts) when is_binary(agent_id) and is_list(opts) do
    with {:ok, pagination} <- pagination(opts),
         {:ok, sessions} <- session_records(agent_id, pagination) do
      {:ok, Enum.map(sessions, &public_summary/1)}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def list_summaries(agent_id, _opts) when not is_binary(agent_id),
    do: {:error, :invalid_agent_id}

  def list_summaries(_agent_id, _opts), do: {:error, :invalid_session_options}

  @doc false
  @spec destroy_for_agent(String.t()) :: :ok | {:error, term()}
  def destroy_for_agent(agent_id) when is_binary(agent_id) do
    transact(fn ->
      query =
        Session
        |> Ash.Query.filter(agent_id == ^agent_id)
        |> Ash.Query.sort(:id)

      with {:ok, sessions} <- Ash.read(query, domain: Domain, authorize?: false),
           :ok <- destroy_sessions(sessions) do
        :ok
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, _reason} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def destroy_for_agent(_agent_id), do: {:error, :invalid_agent_id}

  @doc "Returns one Session and its ordered Messages."
  @spec get(String.t()) :: {:ok, map()} | {:error, term()}
  def get(id) when is_binary(id) do
    case Ash.get(Session, id, domain: Domain, authorize?: false, not_found_error?: false) do
      {:ok, nil} -> {:error, :session_not_found}
      {:ok, session} -> load_public_session(session)
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def get(_id), do: {:error, :session_not_found}

  @doc "Closes one Session and returns its complete durable value."
  @spec close(String.t()) :: {:ok, map()} | {:error, term()}
  def close(id) when is_binary(id) do
    transact(fn -> close_in_transaction(id) end)
    |> case do
      {:ok, session} -> {:ok, session}
      {:error, reason} -> {:error, reason}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def close(_id), do: {:error, :session_not_found}

  @doc "Stores the message entries and terminal status from one AI response."
  @spec append(String.t(), [map()], keyword()) :: {:ok, map()} | {:error, term()}
  def append(id, encoded_entries, opts \\ [])

  def append(id, encoded_entries, opts)
      when is_binary(id) and is_list(encoded_entries) and is_list(opts) do
    with {:ok, messages} <- ThreadCodec.message_delta(encoded_entries, opts) do
      transact(fn -> append_in_transaction(id, messages) end)
      |> case do
        {:ok, session} -> {:ok, session}
        {:error, reason} -> {:error, reason}
      end
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def append(_id, _entries, _opts), do: {:error, :invalid_session_entries}

  @doc "Creates or returns one exact durable Session request."
  @spec put_request(String.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  def put_request(session_id, idempotency_key, attrs)
      when is_binary(session_id) and is_binary(idempotency_key) and is_map(attrs) do
    transact(fn ->
      with {:ok, session} <- read_for_update(session_id),
           :ok <- open_session(session),
           {:ok, request} <- read_request_by_key(session_id, idempotency_key) do
        request
        |> create_or_match_request(session, idempotency_key, attrs)
        |> case do
          {:ok, value} -> value
          {:error, reason} -> halt(reason)
        end
      end
    end)
    |> normalize_transaction()
  rescue
    _exception -> {:error, @storage_error}
  end

  def put_request(_session_id, _idempotency_key, _attrs),
    do: {:error, :invalid_session_request}

  @doc "Returns one durable Session request."
  @spec get_request(String.t()) :: {:ok, map()} | {:error, term()}
  def get_request(id) when is_binary(id) do
    case Ash.get(SessionRequest, id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} -> {:error, :session_request_not_found}
      {:ok, request} -> {:ok, public_request(request)}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def get_request(_id), do: {:error, :session_request_not_found}

  @doc false
  @spec get_request(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def get_request(session_id, idempotency_key)
      when is_binary(session_id) and is_binary(idempotency_key) do
    case read_request_by_key(session_id, idempotency_key) do
      {:ok, nil} -> {:error, :session_request_not_found}
      {:ok, request} -> {:ok, public_request(request)}
      {:error, _reason} = error -> error
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def get_request(_session_id, _idempotency_key),
    do: {:error, :session_request_not_found}

  @doc "Attaches one exact Agent operation to a Session request."
  @spec attach_operation(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def attach_operation(request_id, operation_id)
      when is_binary(request_id) and is_binary(operation_id) do
    update_request(request_id, fn request ->
      cond do
        is_nil(request.operation_id) ->
          update_request_record(request, %{operation_id: operation_id})

        request.operation_id == operation_id ->
          {:ok, request}

        true ->
          halt(:session_request_operation_conflict)
      end
    end)
  end

  def attach_operation(_request_id, _operation_id),
    do: {:error, :session_request_not_found}

  @doc "Publishes one exact Agent response into the Session transcript."
  @spec publish_request(String.t(), map(), [map()]) :: {:ok, map()} | {:error, term()}
  def publish_request(request_id, response, encoded_entries)
      when is_binary(request_id) and is_map(response) and is_list(encoded_entries) do
    with {:ok, request} <- get_request(request_id),
         {:ok, messages} <-
           ThreadCodec.message_delta(encoded_entries,
             input_visibility: request.input_visibility
           ) do
      transact(fn -> publish_request_in_transaction(request_id, response, messages) end)
      |> normalize_transaction()
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def publish_request(_request_id, _response, _encoded_entries),
    do: {:error, :invalid_session_response}

  @doc "Marks one Session request as a terminal failure."
  @spec fail_request(String.t(), String.t(), map()) :: {:ok, map()} | {:error, term()}
  def fail_request(request_id, code, details)
      when is_binary(request_id) and is_binary(code) and is_map(details) do
    update_request(request_id, fn
      %SessionRequest{state: :published} ->
        halt(:session_request_already_published)

      %SessionRequest{state: :failed} = request ->
        {:ok, request}

      %SessionRequest{} = request ->
        update_request_record(request, %{
          state: :failed,
          failure_code: code,
          failure_details: details
        })
    end)
  end

  def fail_request(_request_id, _code, _details),
    do: {:error, :session_request_not_found}

  @doc "Marks the exact retained Agent result as acknowledged."
  @spec acknowledge_request(String.t()) :: {:ok, map()} | {:error, term()}
  def acknowledge_request(request_id) when is_binary(request_id) do
    update_request(request_id, fn
      %SessionRequest{state: :pending} ->
        halt(:session_request_not_terminal)

      %SessionRequest{acknowledged_at: acknowledged_at} = request
      when not is_nil(acknowledged_at) ->
        {:ok, request}

      %SessionRequest{} = request ->
        update_request_record(request, %{acknowledged_at: DateTime.utc_now()})
    end)
  end

  def acknowledge_request(_request_id), do: {:error, :session_request_not_found}

  @doc "Lists a bounded recovery batch of incomplete Session requests."
  @spec pending_requests(pos_integer()) :: {:ok, [map()]} | {:error, term()}
  def pending_requests(limit) when is_integer(limit) and limit > 0,
    do: incomplete_requests(:session, limit)

  def pending_requests(_limit), do: {:error, :invalid_session_request_query}

  @doc false
  @spec incomplete_requests(:session | :chat, pos_integer()) ::
          {:ok, [map()]} | {:error, term()}
  def incomplete_requests(handoff, limit)
      when handoff in [:session, :chat] and is_integer(limit) and limit > 0 do
    SessionRequest
    |> Ash.Query.filter(handoff == ^handoff and (state == :pending or is_nil(acknowledged_at)))
    |> Ash.Query.sort([:inserted_at, :id])
    |> Ash.Query.limit(limit)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, requests} -> {:ok, Enum.map(requests, &public_request/1)}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def incomplete_requests(_handoff, _limit),
    do: {:error, :invalid_session_request_query}

  defp create_session(%AgentBoundary{} = boundary, attrs) do
    values = %{
      id: Map.get(attrs, :id, "session_#{Jido.Id.uuid7()}"),
      agent_id: boundary.agent_id,
      agent_stream_version: boundary.stream_version,
      agent_definition_version: boundary.definition_version,
      title: Map.get(attrs, :title, "New conversation"),
      metadata: Map.get(attrs, :metadata, %{}),
      status: :open,
      last_message_at_ms: 0
    }

    Session
    |> Ash.Changeset.for_create(:create, values)
    |> Ash.create(domain: Domain, authorize?: false)
    |> case do
      {:ok, record} -> {:ok, record}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp create_or_match_request(nil, session, idempotency_key, attrs) do
    values = %{
      id: Ecto.UUID.generate(),
      session_id: session.id,
      agent_id: session.agent_id,
      idempotency_key: idempotency_key,
      input: Map.fetch!(attrs, :input),
      stream: Map.fetch!(attrs, :stream),
      input_visibility: Map.fetch!(attrs, :input_visibility),
      caller_context: Map.fetch!(attrs, :caller_context),
      handoff: Map.get(attrs, :handoff, :session),
      state: :pending
    }

    SessionRequest
    |> Ash.Changeset.for_create(:create, values)
    |> Ash.create(domain: Domain, authorize?: false)
    |> case do
      {:ok, request} -> {:ok, public_request(request)}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp create_or_match_request(%SessionRequest{} = request, _session, _key, attrs) do
    expected =
      attrs
      |> Map.put_new(:handoff, :session)
      |> Map.take([:input, :stream, :input_visibility, :caller_context, :handoff])

    actual =
      request
      |> Map.from_struct()
      |> Map.take([:input, :stream, :input_visibility, :caller_context, :handoff])

    if actual == expected,
      do: {:ok, public_request(request)},
      else: {:error, {:session_request_idempotency_conflict, request.id}}
  end

  defp read_request_by_key(session_id, idempotency_key) do
    SessionRequest
    |> Ash.Query.filter(session_id == ^session_id and idempotency_key == ^idempotency_key)
    |> Ash.read_one([domain: Domain, authorize?: false] ++ @read_lock)
    |> case do
      {:ok, request} -> {:ok, request}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp publish_request_in_transaction(request_id, response, messages) do
    with {:ok, request} <- read_request_for_update(request_id) do
      case request.state do
        :published ->
          if request.response == response,
            do: public_request(request),
            else: halt(:session_request_publication_conflict)

        :failed ->
          halt(:session_request_failed)

        :pending ->
          case append_in_transaction(request.session_id, messages) do
            {:error, _reason} = error ->
              error

            session when is_map(session) ->
              with {:ok, published} <-
                     update_request_record(request, %{
                       state: :published,
                       response: response,
                       failure_code: nil,
                       failure_details: %{},
                       published_at: DateTime.utc_now()
                     }) do
                public_request(published)
              end
          end
      end
    end
  end

  defp update_request(request_id, update) do
    transact(fn ->
      with {:ok, request} <- read_request_for_update(request_id),
           {:ok, updated} <- update.(request) do
        public_request(updated)
      end
    end)
    |> normalize_transaction()
  rescue
    _exception -> {:error, @storage_error}
  end

  defp read_request_for_update(request_id) do
    case Ash.get(
           SessionRequest,
           request_id,
           [domain: Domain, authorize?: false, not_found_error?: false] ++ @read_lock
         ) do
      {:ok, nil} -> halt(:session_request_not_found)
      {:ok, request} -> {:ok, request}
      {:error, _error} -> halt(@storage_error)
    end
  end

  defp update_request_record(request, attrs) do
    request
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false, atomic_upgrade?: false)
    |> case do
      {:ok, updated} -> {:ok, updated}
      {:error, _error} -> halt(@storage_error)
    end
  end

  defp pagination(opts) do
    if Keyword.keyword?(opts) and Keyword.keys(opts) -- [:limit, :offset] == [] do
      limit = Keyword.get(opts, :limit, @default_list_limit)
      offset = Keyword.get(opts, :offset, 0)

      if is_integer(limit) and limit in 1..@maximum_list_limit and is_integer(offset) and
           offset >= 0,
         do: {:ok, %{limit: limit, offset: offset}},
         else: {:error, :invalid_session_options}
    else
      {:error, :invalid_session_options}
    end
  end

  defp session_records(agent_id, %{limit: limit, offset: offset}) do
    Session
    |> Ash.Query.filter(agent_id == ^agent_id)
    |> Ash.Query.sort(updated_at: :desc, id: :asc)
    |> Ash.Query.limit(limit)
    |> Ash.Query.offset(offset)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, sessions} -> {:ok, sessions}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp load_public_sessions(sessions) do
    Enum.reduce_while(sessions, {:ok, []}, fn session, {:ok, values} ->
      case load_public_session(session) do
        {:ok, value} -> {:cont, {:ok, [value | values]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, values} -> {:ok, Enum.reverse(values)}
      {:error, _reason} = error -> error
    end
  end

  defp load_public_session(session) do
    case message_records(session.id) do
      {:ok, messages} -> {:ok, public_session(session, messages)}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp close_in_transaction(id) do
    with {:ok, session} <- read_for_update(id),
         {:ok, session} <- close_record(session),
         {:ok, messages} <- message_records(id) do
      public_session(session, messages)
    end
  end

  defp close_record(%Session{status: :closed} = session), do: {:ok, session}

  defp close_record(%Session{status: :open} = session) do
    session
    |> Ash.Changeset.for_update(:close, %{})
    |> Ash.update(domain: Domain, authorize?: false)
    |> case do
      {:ok, closed} -> {:ok, closed}
      {:error, _error} -> halt(@storage_error)
    end
  end

  defp message_records(session_id) do
    Message
    |> Ash.Query.filter(session_id == ^session_id)
    |> Ash.Query.sort([:position, :id])
    |> Ash.read(domain: Domain, authorize?: false)
  end

  defp append_in_transaction(id, messages) do
    with {:ok, session} <- read_for_update(id),
         :ok <- open_session(session),
         {:ok, existing} <- message_records(id),
         {:ok, stored, added?} <- store_messages(id, messages, existing),
         {:ok, session} <- record_activity(session, messages, added?) do
      public_session(session, stored)
    end
  end

  defp read_for_update(id) do
    case Ash.get(
           Session,
           id,
           [domain: Domain, authorize?: false, not_found_error?: false] ++ @read_lock
         ) do
      {:ok, nil} -> halt(:session_not_found)
      {:ok, session} -> {:ok, session}
      {:error, _error} -> halt(@storage_error)
    end
  end

  defp open_session(%Session{status: :open}), do: :ok
  defp open_session(%Session{}), do: halt(:session_closed)

  defp store_messages(session_id, messages, existing) do
    existing_by_id = Map.new(existing, &{&1.id, &1})

    messages
    |> Enum.reduce_while(
      {:ok, existing, length(existing), false},
      fn attrs, {:ok, stored, position, added?} ->
        case Map.get(existing_by_id, attrs.id) do
          nil ->
            attrs = message_attributes(attrs, session_id, position)

            case create_message(attrs) do
              {:ok, message} ->
                {:cont, {:ok, stored ++ [message], position + 1, true}}

              {:error, reason} ->
                {:halt, halt(reason)}
            end

          message ->
            if same_message?(message, attrs),
              do: {:cont, {:ok, stored, position, added?}},
              else: {:halt, halt(:session_message_conflict)}
        end
      end
    )
    |> case do
      {:ok, stored, _position, added?} -> {:ok, stored, added?}
      {:error, _reason} = error -> error
    end
  end

  defp create_message(attrs) do
    Message
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
    |> case do
      {:ok, message} -> {:ok, message}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp destroy_sessions(sessions) do
    Enum.reduce_while(sessions, :ok, fn session, :ok ->
      case Ash.destroy(session, domain: Domain, authorize?: false) do
        :ok -> {:cont, :ok}
        {:ok, _session} -> {:cont, :ok}
        {:error, _error} -> {:halt, halt(@storage_error)}
      end
    end)
  end

  defp message_attributes(message, session_id, position) do
    %{
      id: message.id,
      session_id: session_id,
      position: position,
      role: message.role,
      payload: message.payload,
      refs: message.refs,
      request_id: message.request_id,
      run_id: message.run_id,
      status: message.status,
      occurred_at_ms: message.occurred_at_ms
    }
  end

  defp same_message?(message, attrs) do
    Enum.all?(
      [:id, :role, :payload, :refs, :request_id, :run_id, :status, :occurred_at_ms],
      &(Map.fetch!(message, &1) == Map.fetch!(attrs, &1))
    )
  end

  defp record_activity(session, _messages, false), do: {:ok, session}

  defp record_activity(session, messages, true) do
    case List.last(messages) do
      nil ->
        {:ok, session}

      last ->
        title = first_title(session, messages)

        session
        |> Ash.Changeset.for_update(:record_activity, %{
          title: title,
          last_message_at_ms: max(session.last_message_at_ms, last.occurred_at_ms)
        })
        |> Ash.update(domain: Domain, authorize?: false)
        |> case do
          {:ok, updated} -> {:ok, updated}
          {:error, _error} -> halt(@storage_error)
        end
    end
  end

  defp first_title(%Session{title: "New conversation"}, messages) do
    Enum.find_value(messages, "New conversation", fn
      %{role: :user, payload: %{"content" => content}} when is_binary(content) -> title(content)
      _message -> nil
    end)
  end

  defp first_title(session, _messages), do: session.title

  defp title(content) do
    content = String.trim(content)
    if String.length(content) > 48, do: String.slice(content, 0, 45) <> "…", else: content
  end

  defp public_session(session, messages) do
    session
    |> public_summary()
    |> Map.put(:messages, Enum.map(messages, &public_message/1))
  end

  defp public_summary(session) do
    %{
      id: session.id,
      agent_id: session.agent_id,
      agent_stream_version: session.agent_stream_version,
      agent_definition_version: session.agent_definition_version,
      title: session.title,
      status: session.status,
      closed_at: session.closed_at,
      metadata: session.metadata,
      last_message_at_ms: session.last_message_at_ms,
      inserted_at: session.inserted_at,
      updated_at: session.updated_at
    }
  end

  defp public_message(message) do
    %{
      id: message.id,
      session_id: message.session_id,
      position: message.position,
      role: message.role,
      payload: message.payload,
      refs: message.refs,
      request_id: message.request_id,
      run_id: message.run_id,
      status: message.status,
      occurred_at_ms: message.occurred_at_ms,
      inserted_at: message.inserted_at
    }
  end

  defp public_request(request) do
    %{
      id: request.id,
      session_id: request.session_id,
      agent_id: request.agent_id,
      idempotency_key: request.idempotency_key,
      input: request.input,
      stream: request.stream,
      input_visibility: request.input_visibility,
      caller_context: request.caller_context,
      handoff: request.handoff,
      state: request.state,
      operation_id: request.operation_id,
      response: request.response,
      failure_code: request.failure_code,
      failure_details: request.failure_details,
      published_at: request.published_at,
      acknowledged_at: request.acknowledged_at,
      inserted_at: request.inserted_at,
      updated_at: request.updated_at
    }
  end

  defp normalize_transaction({:ok, value}), do: {:ok, value}
  defp normalize_transaction({:error, reason}), do: {:error, reason}

  defp transact(fun) do
    Process.delete(@transaction_error_key)
    result = Ash.transact(@resources, fun, timeout: 15_000)
    original_error = Process.delete(@transaction_error_key)

    case result do
      {:ok, value} -> {:ok, value}
      {:error, _error} when not is_nil(original_error) -> {:error, original_error}
      {:error, _error} -> {:error, @storage_error}
    end
  after
    Process.delete(@transaction_error_key)
  end

  defp halt(reason) do
    Process.put(@transaction_error_key, reason)
    {:error, reason}
  end
end
