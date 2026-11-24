defmodule Jidoka.Runtime.Sessions.Store do
  @moduledoc """
  Closed persistence boundary for durable AI Sessions and Messages.

  Ash Resources and adapter errors do not leave this module.
  """

  require Ash.Query

  alias Jidoka.Runtime.Conversation
  alias Jidoka.Runtime.Sessions.{Domain, Message, Session}

  @storage_error :session_storage_error
  @default_list_limit 50
  @maximum_list_limit 100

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
         {:ok, sessions} <- session_records(agent_id, pagination, false) do
      {:ok, Enum.map(sessions, &public_summary/1)}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def list_summaries(agent_id, _opts) when not is_binary(agent_id),
    do: {:error, :invalid_agent_id}

  def list_summaries(_agent_id, _opts), do: {:error, :invalid_session_options}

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

  defp session_records(agent_id, %{limit: limit, offset: offset}, include_document? \\ true) do
    query =
      if include_document?,
        do: Ash.Query.new(Session),
        else: Ash.Query.deselect(Session, [:document])

    query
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

  def load_public_session(%Session{document: document} = session) when is_map(document) do
    with {:ok, messages} <- Conversation.messages(document) do
      {:ok, session |> public_summary() |> Map.put(:messages, messages)}
    end
  end

  def load_public_session(session) do
    case message_records(session.id) do
      {:ok, messages} -> {:ok, public_session(session, messages)}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  defp message_records(session_id) do
    Message
    |> Ash.Query.filter(session_id == ^session_id)
    |> Ash.Query.sort([:position, :id])
    |> Ash.read(domain: Domain, authorize?: false)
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
      definition_version: session.agent_definition_version,
      revision: session.revision,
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
end
