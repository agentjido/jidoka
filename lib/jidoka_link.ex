defmodule JidokaLink do
  use Boundary, top_level?: true, deps: [Jidoka], exports: [BrowserAuth, MCP, ACP, A2A, Operation]

  @moduledoc """
  The client boundary for the Jidoka backend.

  The Elixir facade builds a Signal and calls `handle/2`. Published operations
  use their versioned schemas. Local operations carry Elixir arguments and
  return the original values in the caller's process.

  For a Signal request, the caller supplies a trusted context. An adapter
  builds this context from authenticated identity and grants. Each grant
  names one operation and one target. Signal fields contain request data.
  """

  alias Jido.Signal
  alias Jido.Signal.Codec
  alias Jidoka.Accounts.{Scope, User}

  alias JidokaLink.{
    Catalog,
    ChatPostApproval,
    ExternalAccess,
    ManagedAccess,
    Middleware,
    Subscriptions
  }

  alias JidokaLink.Signals.LocalRequest

  import JidokaLink.Facade, only: [defsignal: 2]

  @max_batch_size 100
  @default_codec_payload_bytes 10_000_000
  @operator_turn_history ~w(chat.turns.search chat.turns.read)
  @operator_room_queries ~w(chat.rooms.get chat.history chat.message.get chat.search)
  @operator_authoring ~w(agents.propose_chat agents.inspect_chat agents.propose_chat_revision agents.chat_tests agents.run_chat_test
                         agents.chat_schedules)
  @operator_agent_writes ~w(agents.create_chat agents.activate agents.create agents.revise)

  @type grant :: {operation_id :: String.t(), target_id :: String.t()}
  @type context :: %{
          required(:principal) => {:human | :agent | :peer, String.t()},
          required(:grants) => MapSet.t(grant()),
          optional(:event_stream) => pid(),
          optional(atom()) => term()
        }

  @doc false
  defdelegate child_spec(opts), to: Catalog

  @doc "Calls an in-process Agent or Action workbench operation."
  defsignal(agents(request), [:agents, request])

  @doc "Calls a published Agent operation and unwraps its Signal reply."
  defsignal(agents(context, request), [context, :agents, request])

  @doc "Calls a Chat operation."
  defsignal(chat(request), [:chat, request])

  @doc "Calls a published Chat operation and unwraps its Signal reply."
  def chat(context, {:post, room_id, text, retry_key}),
    do: chat(context, {:post, room_id, text, retry_key, %{}})

  def chat(context, {:history, room_id}),
    do: chat(context, {:history, room_id, %{}})

  def chat(context, :list), do: chat(context, {:list, %{}})

  def chat(context, {:start, agent, retry_key}) do
    input = %{"agent_id" => agent, "retry_key" => retry_key}

    with {:ok, signal} <- Catalog.request_signal("chat.start", input, "/jidoka/link/local"),
         do: unwrap_reply(context, signal)
  end

  defsignal(chat(context, request), [context, :chat, request])

  @doc """
  Approves one validated Chat post for a managed Link credential with a
  `chat.post.approved` grant on the target room.

  This local API accepts the authenticated owner's trusted Scope. The host
  calls it after the approval decision and keeps the approval for retries.
  """
  def approve_chat_post(
        %Scope{user: %User{id: owner, node_owner: true}, binding_id: binding},
        token,
        input
      )
      when is_map(input) do
    with {:ok, %{principal: {:human, ^owner}, binding_id: ^binding} = context} <-
           ManagedAccess.context(token, "link"),
         {:ok, signal} <- Catalog.request_signal("chat.post", input, "/jidoka/link/approval"),
         {:ok, validated} <- Catalog.validate_chat_post(signal, context) do
      {:ok, ChatPostApproval.issue(context, validated)}
    else
      {:error, _reason} = error -> error
      _other -> {:error, :unauthorized}
    end
  end

  def approve_chat_post(_scope, _token, _input), do: {:error, :unauthorized}

  @doc """
  Dispatches the approved Chat post after loading the current credential grants.

  Keep the same input and retry key when the result is lost.
  A trusted host may provide the Turn and Action call IDs for the write receipt.
  """
  def post_approved_chat(token, input, approval, trace \\ %{})

  def post_approved_chat(token, input, %ChatPostApproval{} = approval, trace)
      when is_map(input) and is_map(trace) do
    with {:ok, context} <- ManagedAccess.context(token, "link"),
         {:ok, signal} <- Catalog.request_signal("chat.post", input, "/jidoka/link/approval") do
      context = Map.merge(context, %{chat_post_approval: approval, link_turn: trace})
      unwrap_reply(context, signal)
    end
  end

  def post_approved_chat(_token, _input, _approval, _trace), do: {:error, :approval_required}

  @doc "Finds published Link operations available to the caller."
  defsignal(catalog(context, request), [context, :catalog, request])

  @doc "Changes subscriptions on an open Link event stream."
  defsignal(subscriptions(context, request), [context, :subscriptions, request])

  @doc "Calls an inference settings operation."
  defsignal(inference(request), [:inference, request])

  @doc "Calls a first-run setup operation."
  defsignal(onboarding(request), [:onboarding, request])

  @doc "Calls an in-process authentication operation."
  defsignal(authentication(request), [:authentication, request])

  @doc "Reads the system workbench status."
  defsignal(system_health(), [:system, :health])

  @doc "Reads or controls upgrade notifications from the local application."
  defsignal(system(request), [:system, request])

  @doc "Reads one inventory page for an admitted Operator DM turn."
  def operator_inventory(section, offset) do
    operator_call(nil, "system.inventory", %{"section" => section, "offset" => offset})
  end

  @doc "Calls a published operation under the built-in Operator's Link identity."
  def operator_call(room_id, operation, input, trace \\ %{})
      when is_binary(operation) and is_map(input) and is_map(trace) do
    context = room_id |> operator_context(operation, input) |> Map.put(:link_turn, trace)

    with {:ok, signal} <- Catalog.request_signal(operation, input, "/jidoka/link/operator") do
      unwrap_reply(context, signal)
    end
  end

  defp operator_context(room_id, operation, input) do
    principal = {:agent, "operator"}

    grants =
      ExternalAccess.grants_for("operator")
      |> MapSet.reject(fn {op, _target} -> op in @operator_agent_writes end)
      |> MapSet.put({"system.inventory", "operator"})
      |> MapSet.put({"chat.rooms.list", "operator"})

    grants =
      if is_binary(room_id) do
        MapSet.union(grants, MapSet.new(["chat.post" | @operator_room_queries], &{&1, room_id}))
      else
        grants
      end

    # Earlier Operator history tools could read any room the Operator belongs to.
    grants =
      include_history_grant(grants, principal, room_id, operation, input)

    cond do
      operation in ["catalog.search" | @operator_authoring] and
          Jidoka.operator_owner_room?(room_id) ->
        grants =
          MapSet.union(
            grants,
            MapSet.new(@operator_authoring ++ @operator_turn_history, &{&1, room_id})
          )

        %{principal: principal, grants: grants, operator_room_id: room_id}

      operation in @operator_turn_history and Jidoka.operator_owner_room?(room_id) ->
        %{principal: principal, grants: MapSet.put(grants, {operation, room_id})}

      true ->
        %{principal: principal, grants: grants}
    end
  end

  @doc false
  def lua_call(agent_id, operation, input, trace)
      when is_binary(agent_id) and is_binary(operation) and is_map(input) and is_map(trace) do
    context = %{
      principal: {:agent, agent_id},
      grants: Catalog.lua_grants(agent_id),
      link_turn: trace
    }

    input =
      if operation == "catalog.search", do: Map.put_new(input, "detail", "summary"), else: input

    with {:ok, signal} <- Catalog.request_signal(operation, input, "/jidoka/link/lua") do
      unwrap_reply(context, signal, :lua)
    end
  end

  @doc "Handles one request and returns a Signal that refers to the request ID."
  @spec handle(context() | {:in_process, pid()}, Signal.t()) ::
          {:ok, Signal.t()} | {:error, :invalid_context | :invalid_signal}
  def handle(context, %Signal{} = signal), do: handle_signal(context, signal, :link)

  def handle(_context, _request), do: {:error, :invalid_signal}

  defp handle_signal(context, signal, transport) do
    request = Middleware.run(:inbound, signal)

    with {:ok, reply} <- handle_request(context, request, transport) do
      {:ok, Middleware.run(:outbound, reply)}
    end
  end

  defp handle_request(
         %{principal: {kind, principal_id}, grants: %MapSet{}} = context,
         signal,
         transport
       )
       when kind in [:human, :agent, :peer] and is_binary(principal_id) and principal_id != "" do
    dispatch(signal, Map.put(context, :link_transport, transport))
  end

  defp handle_request({:in_process, caller}, signal, :link) when caller == self() do
    dispatch(signal, :in_process)
  end

  defp handle_request(_context, _request, _transport), do: {:error, :invalid_context}

  @doc "Opens a Link event stream owned by the calling process."
  def open_events(%{principal: principal, grants: %MapSet{}} = context) do
    with {:ok, stream} <- Subscriptions.start_link(principal) do
      {:ok, Map.put(context, :event_stream, stream)}
    end
  end

  @doc "Closes the event stream owned by the calling process."
  def close_events(%{event_stream: _stream} = context), do: Subscriptions.close(context)
  def close_events(_context), do: :ok

  @doc false
  def credential_active?(context), do: ManagedAccess.active?(context)

  @doc "Lists managed Signal Link credentials for local inspection without returning secrets."
  defdelegate inspect_managed_credentials(), to: ManagedAccess, as: :inspect_credentials

  @doc "Lists grant IDs that can be inspected without dispatch."
  def inspect_grant_operations, do: ManagedAccess.grants("link")

  @doc "Evaluates one managed Link credential's grant using the published operation rules."
  defdelegate inspect_grant(id, operation, target), to: ManagedAccess

  @doc false
  def watch_credential(context), do: ManagedAccess.watch(context)

  @doc false
  def watch_host_binding(id), do: ManagedAccess.watch_binding(id)

  @doc "Returns the maximum number of Signals in one JSON batch."
  @spec max_batch_size() :: pos_integer()
  def max_batch_size, do: @max_batch_size

  @doc """
  Handles a JSON Signal or a JSON array of 1 to #{@max_batch_size} Signals.

  A batch returns one result per item in input order. Each valid Signal goes
  through `handle/2` independently. A malformed item gets an `invalid_signal`
  error object at its position. An empty or oversized batch returns
  `{:error, :invalid_signal}` before any request runs.
  """
  def handle_json(context, json) when is_binary(json) do
    case String.trim_leading(json) do
      <<"[", _rest::binary>> -> handle_json_batch(context, json)
      _other -> handle_json_signal(context, json)
    end
  end

  def handle_json(_context, _json), do: {:error, :invalid_signal}

  defp handle_json_signal(context, json) do
    with {:ok, %Signal{} = signal} <- Codec.deserialize(json),
         {:ok, reply} <- handle(context, signal) do
      Codec.serialize(reply)
    else
      _other -> {:error, :invalid_signal}
    end
  end

  defp handle_json_batch(context, json) do
    max_bytes = Application.get_env(:jido, :max_payload_bytes, @default_codec_payload_bytes)

    with true <- is_integer(max_bytes) and byte_size(json) <= max_bytes,
         {[_first | _rest] = items, :root, ""} when length(items) <= @max_batch_size <-
           decode_json_batch(json) do
      replies = Enum.map(items, &handle_batch_item(context, &1))
      {:ok, IO.iodata_to_binary(["[", Enum.intersperse(replies, ","), "]"])}
    else
      _other -> {:error, :invalid_signal}
    end
  end

  defp decode_json_batch(json) do
    # Mark duplicate envelope fields as an item error, as the Signal codec does
    # for a single envelope. Nested objects use the default JSON map rules.
    JSON.decode(json, :root,
      array_start: fn
        :root -> {:batch, []}
        _parent -> {:array, []}
      end,
      array_push: fn item, {kind, items} -> {kind, [item | items]} end,
      array_finish: fn {_kind, items}, parent -> {Enum.reverse(items), parent} end,
      object_finish: fn fields, parent ->
        map = Map.new(fields)

        case parent do
          {:batch, _items} when map_size(map) != length(fields) -> {nil, parent}
          _other -> {map, parent}
        end
      end
    )
  end

  defp handle_batch_item(context, item) do
    with {:ok, signal} <- Codec.from_map(item),
         {:ok, reply} <- handle(context, signal) do
      case Codec.serialize(reply) do
        {:ok, json} ->
          json

        {:error, _reason} ->
          "reply_encoding_failed"
          |> error_data()
          |> Map.put("linkreplyto", signal.id)
          |> JSON.encode!()
      end
    else
      {:error, :invalid_context} -> JSON.encode!(error_data("invalid_context"))
      {:error, _reason} -> JSON.encode!(error_data("invalid_signal"))
    end
  end

  @doc "Encodes a mailbox event for the current Link stream."
  def event_json(%{event_stream: stream}, {:jidoka_link_event, stream, %Signal{} = event}),
    do: Codec.serialize(event)

  def event_json(_context, _message), do: :ignore

  defp dispatch(signal, access) do
    case Catalog.run(signal, access) do
      {:error, :invalid_signal} -> {:error, :invalid_signal}
      result -> reply(signal.id, result)
    end
  end

  defp call_facade(group, request) do
    with {:ok, operation, args} <- request_parts(request) do
      signal =
        Signal.new!(
          LocalRequest.type(),
          %{"operation" => "#{group}.#{operation}", "args" => args},
          source: "/jidoka/link/local",
          dataschema: LocalRequest.dataschema()
        )

      with {:ok, result} <- unwrap_reply({:in_process, self()}, signal), do: result
    end
  end

  defp call_facade(context, group, request) do
    with {:ok, operation, args} <- request_parts(request),
         {:ok, signal} <- Catalog.facade_request(group, operation, args) do
      unwrap_reply(context, signal)
    else
      {:error, code} -> {:error, %{"code" => Atom.to_string(code)}}
    end
  end

  defp request_parts(operation) when is_atom(operation), do: {:ok, operation, []}

  defp request_parts(request)
       when is_tuple(request) and tuple_size(request) > 0 and is_atom(elem(request, 0)) do
    [operation | args] = Tuple.to_list(request)
    {:ok, operation, args}
  end

  defp request_parts(_request), do: {:error, :invalid_input}

  defp unwrap_reply(context, request) do
    unwrap_reply(context, request, :link)
  end

  defp unwrap_reply(context, request, transport) do
    case handle_signal(context, request, transport) do
      {:ok, %Signal{data: %{"status" => "ok", "result" => result}}} -> {:ok, result}
      {:ok, %Signal{data: %{"status" => "error", "error" => error}}} -> {:error, error}
      {:error, _reason} = error -> error
    end
  end

  defp reply(request_id, result) do
    reply =
      Signal.new!("jidoka.link.reply", reply_data(result),
        source: "/jidoka/link",
        dataschema: "urn:jidoka:link:reply:1",
        extensions: %{"linkreplyto" => request_id}
      )

    {:ok, reply}
  end

  defp reply_data({:ok, result}), do: %{"status" => "ok", "result" => result}
  defp reply_data({:local_result, result}), do: %{"status" => "ok", "result" => result}

  defp reply_data({:error, %{"code" => _code} = error}) do
    %{"status" => "error", "error" => error}
  end

  defp reply_data({:error, code})
       when code in [
              :unknown_operation,
              :invalid_input,
              :forbidden,
              :approval_mismatch,
              :approval_expired
            ],
       do: error_data(Atom.to_string(code))

  defp reply_data({:error, _reason}), do: error_data("operation_failed")

  defp error_data(code), do: %{"status" => "error", "error" => %{"code" => code}}

  defp include_history_grant(grants, principal, room_id, operation, input) do
    case input do
      %{"room_id" => target} when operation in @operator_room_queries and target != room_id ->
        case Jidoka.get_chat_room(principal, target) do
          {:ok, _room} -> MapSet.put(grants, {operation, target})
          {:error, _reason} -> grants
        end

      _other ->
        grants
    end
  end
end
