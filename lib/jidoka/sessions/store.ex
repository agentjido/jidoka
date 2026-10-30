defmodule Jidoka.Sessions.Store do
  @moduledoc """
  Closed persistence boundary for durable AI Sessions and Messages.

  Ash Resources and adapter errors do not leave this module.
  """

  require Ash.Query

  alias Jidoka.Sessions.{AgentBoundary, Domain, Message, Session, ThreadCodec}

  @resources [Message, Session]
  @storage Application.compile_env!(:jidoka, :storage)
  @read_lock if(@storage.target == :server, do: [lock: "FOR UPDATE"], else: [])
  @storage_error :session_storage_error
  @transaction_error_key {__MODULE__, :transaction_error}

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

  @doc "Lists one Agent's Sessions in recent activity order."
  @spec list(String.t()) :: {:ok, [map()]} | {:error, term()}
  def list(agent_id) when is_binary(agent_id) do
    Session
    |> Ash.Query.filter(agent_id == ^agent_id)
    |> Ash.Query.sort(updated_at: :desc, id: :asc)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, sessions} -> load_public_sessions(sessions)
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def list(_agent_id), do: {:error, :invalid_agent_id}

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

  defp create_session(%AgentBoundary{} = boundary, attrs) do
    values = %{
      id: Map.get(attrs, :id, "session_#{Jido.generate_id()}"),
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
      updated_at: session.updated_at,
      messages: Enum.map(messages, &public_message/1)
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
