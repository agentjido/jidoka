defmodule Jidoka.Sessions do
  use Boundary,
    deps: [Jidoka.{Agents, Capabilities, Repo, Storage}],
    exports: [RecoveryCoordinator, Session]

  @moduledoc """
  Owns durable AI Sessions and ordered Messages.

  Jido AI receives one selected portable Session for each request. Jidoka then
  stores the returned message entries. Jido runtime Turns remain runtime data.
  """

  alias Jidoka.Capabilities
  alias Jido.Signal
  alias Jidoka.Agents.Operation
  alias Jidoka.Sessions.{AgentBoundary, Store, ThreadCodec}

  @request_type "jido.ai.request"
  @allowed_create_keys [:metadata, :title]
  @allowed_list_options [:limit, :offset]
  @allowed_send_options [
    :context,
    :handoff,
    :idempotency_key,
    :input_visibility,
    :jido,
    :stream,
    :timeout
  ]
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

  @doc false
  @spec delete_agent_records(String.t()) :: :ok | {:error, term()}
  defdelegate delete_agent_records(agent_id), to: Store, as: :destroy_for_agent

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
    if durable_agent_client?() do
      send_durable_message(session_id, input, opts)
    else
      send_legacy_message(session_id, input, opts)
    end
  end

  defp send_legacy_message(session_id, input, opts) do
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

  @doc false
  @spec recover_request(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def recover_request(request_id, opts \\ [])

  def recover_request(request_id, opts) when is_binary(request_id) and is_list(opts) do
    with {:ok, request} <- Store.get_request(request_id) do
      recover_stored_request(request, opts)
    end
  end

  def recover_request(_request_id, _opts), do: {:error, :session_request_not_found}

  @doc false
  @spec incomplete_handoffs(:chat, pos_integer()) :: {:ok, [map()]} | {:error, term()}
  def incomplete_handoffs(:chat, limit), do: Store.incomplete_requests(:chat, limit)

  def incomplete_handoffs(_handoff, _limit),
    do: {:error, :invalid_session_request_query}

  @doc false
  @spec acknowledge_handoff(String.t(), keyword()) :: :ok | {:error, term()}
  def acknowledge_handoff(request_id, opts \\ [])

  def acknowledge_handoff(request_id, opts) when is_binary(request_id) and is_list(opts) do
    with {:ok, request} <- Store.get_request(request_id),
         true <- request.handoff == :chat,
         true <- request.state in [:published, :failed],
         :ok <- acknowledge_terminal_request(request, opts) do
      :ok
    else
      false -> {:error, :invalid_session_handoff}
      {:error, _reason} = error -> error
    end
  end

  def acknowledge_handoff(_request_id, _opts), do: {:error, :invalid_session_handoff}

  @doc false
  @spec acknowledge_handoff(String.t(), String.t(), keyword()) :: :ok | {:error, term()}
  def acknowledge_handoff(session_id, idempotency_key, opts)
      when is_binary(session_id) and is_binary(idempotency_key) and is_list(opts) do
    case Store.get_request(session_id, idempotency_key) do
      {:ok, request} ->
        acknowledge_handoff(request.id, opts)

      {:error, :session_request_not_found} = error ->
        if durable_agent_client?(), do: error, else: :ok

      {:error, _reason} = error ->
        error
    end
  end

  def acknowledge_handoff(_session_id, _idempotency_key, _opts),
    do: {:error, :invalid_session_handoff}

  defp send_durable_message(session_id, input, opts) do
    with input when input != "" <- String.trim(input),
         {:ok, session} <- Store.get(session_id),
         :open <- session.status,
         {:ok, boundary} <- AgentBoundary.from_session(session),
         {:ok, agent} <- agent_client().get(session.agent_id),
         true <- AgentBoundary.matches_definition?(boundary, agent),
         {:ok, caller_context} <- caller_context(opts),
         {:ok, stored_context} <- portable_context(caller_context),
         {:ok, input_visibility} <- input_visibility(opts),
         {:ok, handoff} <- handoff(opts),
         {:ok, idempotency_key} <- request_idempotency_key(opts),
         {:ok, request} <-
           Store.put_request(session.id, idempotency_key, %{
             input: input,
             stream: Keyword.get(opts, :stream, false),
             input_visibility: input_visibility,
             caller_context: stored_context,
             handoff: handoff
           }) do
      Jidoka.Sessions.RecoveryCoordinator.wake()
      recover_stored_request(request, opts)
    else
      "" -> {:error, :empty_session_message}
      :closed -> {:error, :session_closed}
      false -> {:error, :session_agent_definition_changed}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_session_response}
    end
  end

  defp recover_stored_request(
         %{state: :published, handoff: :chat, response: response},
         _opts
       ),
       do: {:ok, response}

  defp recover_stored_request(%{state: :published, response: response} = request, opts) do
    with :ok <- acknowledge_terminal_request(request, opts), do: {:ok, response}
  end

  defp recover_stored_request(
         %{state: :failed, handoff: :chat, failure_code: code} = request,
         opts
       ) do
    with :ok <- acknowledge_terminal_request(request, opts) do
      {:error, {:session_request_failed, code}}
    end
  end

  defp recover_stored_request(%{state: :failed, failure_code: code} = request, opts) do
    with :ok <- acknowledge_terminal_request(request, opts) do
      {:error, {:session_request_failed, code}}
    end
  end

  defp recover_stored_request(%{state: :pending} = request, opts) do
    with {:ok, session} <- Store.get(request.session_id),
         :open <- session.status,
         {:ok, boundary} <- AgentBoundary.from_session(session),
         {:ok, agent} <- agent_client().get(request.agent_id),
         true <- AgentBoundary.matches_definition?(boundary, agent),
         {:ok, context} <- Capabilities.put_agent_tool_sources(request.caller_context, agent),
         selected = ThreadCodec.to_session(session),
         context = Map.put(context, :jido_ai_session, selected),
         signal <-
           Signal.new!(
             @request_type,
             %{"input" => request.input, "stream" => request.stream},
             source: "/jidoka/sessions"
           ),
         {:ok, operation} <- ensure_operation(request, signal, opts, context),
         {:ok, terminal} <- await_operation(operation, opts) do
      publish_terminal_request(request, terminal, opts)
    else
      :closed -> {:error, :session_closed}
      false -> {:error, :session_agent_definition_changed}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_session_response}
    end
  end

  defp ensure_operation(request, signal, opts, context) do
    operation_opts = durable_operation_options(opts, context)
    operation_key = "session-request:" <> request.id

    result =
      case request.operation_id do
        operation_id when is_binary(operation_id) ->
          case agent_client().get_operation(operation_id, operation_opts) do
            {:ok, %Operation{state: :pending}} ->
              agent_client().submit_operation(
                request.agent_id,
                signal,
                operation_key,
                operation_opts
              )

            {:ok, %Operation{} = operation} ->
              {:ok, operation}

            {:error, :agent_operation_not_found} ->
              submit_request_operation(request, signal, operation_key, operation_opts)

            {:error, _reason} = error ->
              error
          end

        nil ->
          case agent_client().find_operation(request.agent_id, operation_key) do
            {:ok, %Operation{} = operation} ->
              {:ok, operation}

            {:error, :agent_operation_not_found} ->
              submit_request_operation(request, signal, operation_key, operation_opts)

            {:error, _reason} = error ->
              error
          end
      end

    with {:ok, %Operation{} = operation} <- result,
         {:ok, _request} <- Store.attach_operation(request.id, operation.id) do
      {:ok, operation}
    end
  end

  defp submit_request_operation(request, signal, operation_key, operation_opts) do
    agent_client().submit_operation(request.agent_id, signal, operation_key, operation_opts)
  end

  defp await_operation(%Operation{state: state} = operation, _opts)
       when state in [:terminal, :acknowledged],
       do: {:ok, operation}

  defp await_operation(%Operation{} = operation, opts) do
    timeout = Keyword.get(opts, :timeout, 180_000)
    deadline = System.monotonic_time(:millisecond) + timeout
    poll_operation(operation.id, deadline, opts)
  end

  defp poll_operation(operation_id, deadline, opts) do
    case agent_client().get_operation(operation_id, durable_operation_options(opts, %{})) do
      {:ok, %Operation{state: state} = operation} when state in [:terminal, :acknowledged] ->
        {:ok, operation}

      {:ok, %Operation{}} ->
        if System.monotonic_time(:millisecond) >= deadline do
          {:error, :session_operation_pending}
        else
          receive do
          after
            10 -> poll_operation(operation_id, deadline, opts)
          end
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp publish_terminal_request(request, %Operation{result_status: :committed} = operation, opts) do
    with {:ok, response, entries} <- operation_response(request.session_id, operation),
         {:ok, published} <- Store.publish_request(request.id, response, entries),
         :ok <- finalize_handoff(request, operation, opts) do
      {:ok, published.response}
    end
  end

  defp publish_terminal_request(request, %Operation{} = operation, opts) do
    code = "agent_operation_#{operation.result_status || :invalid}"

    with {:ok, _request} <-
           Store.fail_request(request.id, code, %{"operation_id" => operation.id}),
         {:ok, _operation} <- acknowledge_operation(operation, opts),
         {:ok, _request} <- Store.acknowledge_request(request.id) do
      {:error, {:session_request_failed, code}}
    end
  end

  defp finalize_handoff(%{handoff: :chat}, _operation, _opts), do: :ok

  defp finalize_handoff(request, operation, opts) do
    with {:ok, _operation} <- acknowledge_operation(operation, opts),
         {:ok, _request} <- Store.acknowledge_request(request.id),
         do: :ok
  end

  defp operation_response(session_id, %Operation{result: result}) when is_map(result) do
    response = get_in(result, ["reply", "data"])

    with response when is_map(response) <- response,
         ^session_id <- field(response, :session_id),
         entries when is_list(entries) <- field(response, :session_entries) do
      {:ok, response, entries}
    else
      nil -> {:error, :missing_session_entries}
      _other -> {:error, :invalid_session_response}
    end
  end

  defp operation_response(_session_id, _operation), do: {:error, :invalid_session_response}

  defp acknowledge_operation(%Operation{state: :acknowledged} = operation, _opts),
    do: {:ok, operation}

  defp acknowledge_operation(%Operation{} = operation, opts),
    do: agent_client().acknowledge_operation(operation.id, durable_operation_options(opts, %{}))

  defp acknowledge_terminal_request(%{acknowledged_at: acknowledged_at}, _opts)
       when not is_nil(acknowledged_at),
       do: :ok

  defp acknowledge_terminal_request(%{operation_id: nil} = request, _opts) do
    with {:ok, _request} <- Store.acknowledge_request(request.id), do: :ok
  end

  defp acknowledge_terminal_request(%{operation_id: operation_id} = request, opts) do
    operation_opts = durable_operation_options(opts, %{})

    with {:ok, operation} <- agent_client().get_operation(operation_id, operation_opts),
         {:ok, _operation} <- acknowledge_operation(operation, opts),
         {:ok, _request} <- Store.acknowledge_request(request.id),
         do: :ok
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

  defp handoff(opts) do
    case Keyword.get(opts, :handoff, :session) do
      handoff when handoff in [:session, :chat] -> {:ok, handoff}
      _handoff -> {:error, :invalid_session_options}
    end
  end

  defp call_options(opts, context) do
    opts
    |> Keyword.take([:jido, :timeout])
    |> Keyword.put(:context, context)
  end

  defp durable_operation_options(opts, context) do
    opts
    |> Keyword.take([:jido, :timeout])
    |> then(fn operation_opts ->
      if map_size(context) == 0,
        do: operation_opts,
        else: Keyword.put(operation_opts, :context, context)
    end)
  end

  defp request_idempotency_key(opts) do
    case Keyword.get(opts, :idempotency_key) do
      nil -> {:ok, "request-#{Ecto.UUID.generate()}"}
      key when is_binary(key) and byte_size(key) in 1..255 -> {:ok, key}
      _key -> {:error, :invalid_session_idempotency_key}
    end
  end

  defp portable_context(context) do
    with {:ok, encoded} <- Jason.encode(context),
         {:ok, decoded} <- Jason.decode(encoded),
         true <- is_map(decoded) do
      {:ok, decoded}
    else
      _error -> {:error, :invalid_session_context}
    end
  end

  defp ai_operation?(%{"signal_type" => @request_type}), do: true
  defp ai_operation?(_operation), do: false

  defp field(map, key) when is_map(map),
    do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp field(_value, _key), do: nil

  defp agent_client do
    Application.get_env(:jidoka, :sessions_agent_client, Jidoka.Agents)
  end

  defp durable_agent_client? do
    client = agent_client()

    Enum.all?(
      [
        {:find_operation, 2},
        {:submit_operation, 4},
        {:get_operation, 2},
        {:acknowledge_operation, 2}
      ],
      fn {function, arity} -> function_exported?(client, function, arity) end
    )
  end
end
