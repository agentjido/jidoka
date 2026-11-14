defmodule Jidoka.Sessions do
  use Boundary,
    deps: [Jidoka.{Agents, Capabilities, Repo, Storage}],
    exports: [Session]

  @moduledoc """
  Owns durable AI Sessions and ordered Messages.

  Jido AI receives one selected portable Session for each request. Jidoka then
  stores the returned message entries. Jido runtime Turns remain runtime data.
  """

  alias Jidoka.Capabilities
  alias Jidoka.Sessions.{AgentBoundary, Store, ThreadCodec}

  @request_type "jido.ai.request"
  @allowed_create_keys [:metadata, :title]
  @allowed_list_options [:limit, :offset]
  @allowed_send_options [:context, :input_visibility, :jido, :stream, :timeout]
  @persistence_failed_event [:jidoka, :sessions, :persistence_failed]

  @type session_view :: map()

  @doc "Creates one durable Session for an Agent."
  @spec create(String.t(), map() | keyword()) :: {:ok, session_view()} | {:error, term()}
  def create(agent_id, attrs \\ %{})

  def create(agent_id, attrs) do
    with {:ok, attrs} <- create_attributes(attrs),
         {:ok, agent} <- Jidoka.Agents.get(agent_id),
         true <- Enum.any?(agent.derived.operations, &ai_operation?/1),
         {:ok, boundary} <- AgentBoundary.from_agent(agent) do
      Store.create(boundary, attrs)
    else
      false -> {:error, :agent_has_no_ai_session}
      {:error, _reason} = error -> error
    end
  end

  @doc "Lists one bounded page of an Agent's durable Sessions."
  @spec list(String.t(), keyword()) :: {:ok, [session_view()]} | {:error, term()}
  def list(agent_id, opts \\ []) do
    with {:ok, opts} <- list_options(opts), do: Store.list(agent_id, opts)
  end

  @doc "Lists one bounded page of Session summaries without Messages."
  @spec list_summaries(String.t(), keyword()) :: {:ok, [session_view()]} | {:error, term()}
  def list_summaries(agent_id, opts \\ []) do
    with {:ok, opts} <- list_options(opts), do: Store.list_summaries(agent_id, opts)
  end

  @doc "Returns one durable Session and its ordered Messages."
  @spec get(String.t()) :: {:ok, session_view()} | {:error, term()}
  def get(session_id), do: Store.get(session_id)

  @doc "Closes one durable Session. A closed Session cannot accept Messages."
  @spec close(String.t()) :: {:ok, session_view()} | {:error, term()}
  def close(session_id), do: Store.close(session_id)

  @doc "Converts portable Session entries to the new messages in order."
  @spec message_delta([term()]) :: {:ok, [map()]} | {:error, term()}
  def message_delta(entries), do: ThreadCodec.message_delta(entries)

  @doc "Returns the visible text from a Session message payload."
  @spec visible_text(term()) :: String.t()
  defdelegate visible_text(payload), to: ThreadCodec

  @doc "Runs one AI request with the selected Session and stores its new Messages."
  @spec send_message(String.t(), String.t(), keyword()) :: term() | {:error, term()}
  def send_message(session_id, input, opts \\ [])

  def send_message(session_id, input, opts)
      when is_binary(session_id) and is_binary(input) and is_list(opts) do
    if Keyword.keyword?(opts) and Keyword.keys(opts) -- @allowed_send_options == [] do
      case :global.trans({{__MODULE__, :send_message, session_id}, self()}, fn ->
             send_selected_message(session_id, input, opts)
           end) do
        :aborted -> {:error, :session_busy}
        result -> result
      end
    else
      {:error, :invalid_session_options}
    end
  end

  def send_message(_session_id, _input, _opts), do: {:error, :invalid_session_message}

  defp send_selected_message(session_id, input, opts) do
    with input when input != "" <- String.trim(input),
         {:ok, session} <- Store.get(session_id),
         :open <- session.status,
         {:ok, boundary} <- AgentBoundary.from_session(session),
         {:ok, agent} <- agent_client().get(session.agent_id),
         true <- AgentBoundary.matches_definition?(boundary, agent),
         {:ok, context} <- caller_context(opts),
         {:ok, context} <- Capabilities.put_agent_tool_sources(context, agent),
         {:ok, input_visibility} <- input_visibility(opts),
         selected = ThreadCodec.to_session(session),
         context = Map.put(context, :jido_ai_session, selected),
         call_opts = call_options(opts, context),
         request = %{"input" => input, "stream" => Keyword.get(opts, :stream, false)},
         {:ok, response} <-
           agent_client().call(session.agent_id, @request_type, request, call_opts),
         ^session_id <- field(response, :session_id),
         entries when is_list(entries) <- field(response, :session_entries),
         {:ok, _session} <- persist_response(session_id, response, entries, input_visibility) do
      {:ok, response}
    else
      "" -> {:error, :empty_session_message}
      :closed -> {:error, :session_closed}
      false -> {:error, :session_agent_definition_changed}
      nil -> {:error, :missing_session_entries}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_session_response}
    end
  end

  defp create_attributes(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs),
      do: create_attributes(Map.new(attrs)),
      else: {:error, :invalid_session}
  end

  defp create_attributes(attrs) when is_map(attrs) and not is_struct(attrs) do
    attrs = Map.new(attrs, fn {key, value} -> {normalize_create_key(key), value} end)

    if Enum.all?(Map.keys(attrs), &(&1 in @allowed_create_keys)) and valid_create_values?(attrs),
      do: {:ok, attrs},
      else: {:error, :invalid_session}
  end

  defp create_attributes(_attrs), do: {:error, :invalid_session}

  defp normalize_create_key("metadata"), do: :metadata
  defp normalize_create_key("title"), do: :title
  defp normalize_create_key(key), do: key

  defp valid_create_values?(attrs) do
    valid_title?(Map.fetch(attrs, :title)) and valid_metadata?(Map.fetch(attrs, :metadata))
  end

  defp valid_title?(:error), do: true

  defp valid_title?({:ok, title}) when is_binary(title),
    do: String.valid?(title) and String.length(title) in 1..200

  defp valid_title?({:ok, _title}), do: false

  defp valid_metadata?(:error), do: true
  defp valid_metadata?({:ok, metadata}), do: is_map(metadata) and not is_struct(metadata)

  defp list_options(opts) when is_list(opts) do
    if Keyword.keyword?(opts) and Keyword.keys(opts) -- @allowed_list_options == [],
      do: {:ok, opts},
      else: {:error, :invalid_session_options}
  end

  defp list_options(_opts), do: {:error, :invalid_session_options}

  defp persist_response(session_id, response, entries, input_visibility) do
    case Store.append(session_id, entries, input_visibility: input_visibility) do
      {:ok, session} ->
        {:ok, session}

      {:error, reason} ->
        metadata = persistence_failure_metadata(session_id, response, reason)
        :telemetry.execute(@persistence_failed_event, %{count: 1}, metadata)
        {:error, {:session_persistence_failed, metadata}}
    end
  end

  defp persistence_failure_metadata(session_id, response, reason) do
    %{
      session_id: session_id,
      request_id: safe_response_id(field(response, :request_id)),
      run_id: safe_response_id(field(response, :run_id)),
      reason: safe_persistence_reason(reason)
    }
  end

  defp safe_response_id(value) when is_binary(value) and byte_size(value) <= 255, do: value
  defp safe_response_id(_value), do: nil

  defp safe_persistence_reason(reason)
       when reason in [
              :invalid_session_entries,
              :session_closed,
              :session_message_conflict,
              :session_not_found,
              :session_storage_error
            ],
       do: reason

  defp safe_persistence_reason(_reason), do: :unknown

  defp caller_context(opts) do
    case Keyword.get(opts, :context, %{}) do
      context when is_map(context) and not is_struct(context) ->
        if Map.has_key?(context, :jido_ai_session) or
             Map.has_key?(context, :jido_ai_tool_sources),
           do: {:error, :reserved_session_context},
           else: {:ok, context}

      _context ->
        {:error, :invalid_session_context}
    end
  end

  defp input_visibility(opts) do
    case Keyword.get(opts, :input_visibility, :visible) do
      visibility when visibility in [:visible, :internal] -> {:ok, visibility}
      _visibility -> {:error, :invalid_session_options}
    end
  end

  defp call_options(opts, context) do
    opts
    |> Keyword.take([:jido, :timeout])
    |> Keyword.put(:context, context)
  end

  defp ai_operation?(%{"signal_type" => @request_type}), do: true
  defp ai_operation?(_operation), do: false

  defp field(map, key) when is_map(map),
    do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp field(_value, _key), do: nil

  defp agent_client do
    Application.get_env(:jidoka, :sessions_agent_client, Jidoka.Agents)
  end
end
