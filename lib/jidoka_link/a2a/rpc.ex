defmodule JidokaLink.A2A.RPC do
  @moduledoc false

  alias JidokaLink.Adapters.Chat

  @wait_timeout 55_000
  @send_grants ~w(chat.prompt chat.turn)
  @unsupported ~w(SendStreamingMessage SubscribeToTask ListTasks GetExtendedAgentCard)

  @doc "Builds the A2A Agent Card for the selected endpoint."
  def card(agent_id, url) do
    %{
      "name" => agent_id,
      "description" => "Exchange text messages with this Jidoka Agent.",
      "supportedInterfaces" => [
        %{"url" => url, "protocolBinding" => "JSONRPC", "protocolVersion" => "1.0"}
      ],
      "version" => "0.1.0",
      "capabilities" => %{"streaming" => false, "pushNotifications" => false},
      "defaultInputModes" => ["text/plain"],
      "defaultOutputModes" => ["text/plain"],
      "securitySchemes" => %{"bearer" => %{"httpAuthSecurityScheme" => %{"scheme" => "bearer"}}},
      "securityRequirements" => [%{"schemes" => %{"bearer" => %{"list" => []}}}],
      "skills" => [
        %{
          "id" => "chat",
          "name" => "Chat",
          "description" => "Reply to a text message.",
          "tags" => ["chat"]
        }
      ]
    }
  end

  @doc "Dispatches an A2A JSON-RPC request."
  def handle(context, agent_id, %{"jsonrpc" => "2.0", "id" => id, "method" => method} = body)
      when (is_binary(id) or is_integer(id)) and is_binary(method) do
    with :ok <- check_send_grants(method, context, agent_id),
         {:ok, result} <- dispatch(method, context, agent_id, Map.get(body, "params", %{})) do
      %{"jsonrpc" => "2.0", "id" => id, "result" => result}
    else
      {:error, code} -> error(id, code)
    end
  end

  def handle(_context, _agent_id, _body), do: error(nil, :invalid_request)

  @doc "Builds the error for an unsupported protocol version."
  def unsupported_version(%{"id" => id}) when is_binary(id) or is_integer(id),
    do: error(id, :version)

  def unsupported_version(_body), do: error(nil, :version)

  # A send needs both operations. Check before it can create a room or queue a turn.
  defp check_send_grants("SendMessage", %{grants: grants}, agent_id) do
    if Enum.all?(@send_grants, &MapSet.member?(grants, {&1, agent_id})),
      do: :ok,
      else: {:error, "forbidden"}
  end

  defp check_send_grants(_method, _context, _agent_id), do: :ok

  defp dispatch("SendMessage", context, agent_id, %{"message" => message} = params)
       when is_map(message) do
    request = &JidokaLink.handle(context, &1)

    with {:ok, mode} <- mode(Map.get(params, "configuration", %{})),
         {:ok, message_id, text} <- input(message),
         {:ok, room} <- room(request, agent_id, message["contextId"], message_id),
         target = %{"agent_id" => agent_id, "room_id" => room},
         data = Map.merge(target, %{"retry_key" => message_id, "text" => text}),
         {:ok, %{"turn_id" => id}} <- Chat.call(request, "prompt", data),
         turn = Map.put(target, "turn_id", id),
         {:ok, outcome} <- read_turn(mode, request, context, turn) do
      {:ok, %{"task" => task(room, outcome)}}
    end
  end

  defp dispatch(method, context, agent_id, %{"id" => id})
       when method in ["GetTask", "CancelTask"] do
    with {:ok, room, turn_id} <- task_parts(id),
         operation = if(method == "GetTask", do: "turn", else: "cancel"),
         {:ok, outcome} <-
           Chat.call(&JidokaLink.handle(context, &1), operation, %{
             "agent_id" => agent_id,
             "room_id" => room,
             "turn_id" => turn_id
           }) do
      {:ok, task(room, outcome)}
    end
  end

  defp dispatch(method, _context, _agent_id, _params) when method in @unsupported,
    do: {:error, :unsupported_operation}

  defp dispatch(method, _context, _agent_id, _params)
       when method in ["SendMessage", "GetTask", "CancelTask"],
       do: {:error, :invalid_params}

  defp dispatch(_method, _context, _agent_id, _params), do: {:error, :unknown_method}

  defp input(%{"taskId" => id}) when is_binary(id) and id != "",
    do: {:error, :unsupported_operation}

  defp input(%{"messageId" => id, "parts" => [_ | _] = parts, "role" => role})
       when is_binary(id) and byte_size(id) in 1..255 and role in ["ROLE_USER", "user"] do
    if Enum.all?(parts, &text_part?/1) do
      {:ok, id, Enum.map_join(parts, "\n", & &1["text"])}
    else
      {:error, :unsupported_content}
    end
  end

  defp input(_message), do: {:error, :invalid_params}

  defp text_part?(%{"text" => text} = part), do: is_binary(text) and map_size(part) == 1
  defp text_part?(_part), do: false

  defp mode(configuration) when is_map(configuration) do
    modes = Map.get(configuration, "acceptedOutputModes", [])

    cond do
      Map.has_key?(configuration, "taskPushNotificationConfig") -> {:error, :push_not_supported}
      not is_list(modes) -> {:error, :invalid_params}
      modes != [] and "text/plain" not in modes -> {:error, :unsupported_content}
      Map.get(configuration, "returnImmediately") == true -> {:ok, :immediate}
      Map.get(configuration, "returnImmediately", false) == false -> {:ok, :wait}
      true -> {:error, :invalid_params}
    end
  end

  defp mode(_configuration), do: {:error, :invalid_params}

  defp room(request, agent_id, nil, message_id) do
    with {:ok, %{"room_id" => room}} <-
           Chat.call(request, "start", %{"agent_id" => agent_id, "retry_key" => message_id}),
         do: {:ok, room}
  end

  defp room(_request, _agent_id, room, _message_id)
       when is_binary(room) and byte_size(room) in 1..255,
       do: {:ok, room}

  defp room(_request, _agent_id, _room, _message_id), do: {:error, :invalid_params}

  defp read_turn(:wait, _request, context, turn) do
    Chat.await(fn _turn, wait -> Chat.with_local_events(context, wait) end, turn, @wait_timeout)
  end

  defp read_turn(:immediate, request, _context, turn), do: Chat.call(request, "turn", turn)

  defp task_parts(id) when is_binary(id) and byte_size(id) <= 511 do
    case String.split(id, ".", parts: 2) do
      ["room_" <> _ = room, "reply_" <> _ = turn] -> {:ok, room, turn}
      _other -> {:error, :invalid_params}
    end
  end

  defp task_parts(_id), do: {:error, :invalid_params}

  defp task(room, %{"turn_id" => id, "status" => status} = outcome) do
    task = %{
      "id" => room <> "." <> id,
      "contextId" => room,
      "status" => %{"state" => state(status)}
    }

    case outcome do
      %{"reply" => %{"message_id" => reply_id, "text" => text}} ->
        Map.put(task, "artifacts", [%{"artifactId" => reply_id, "parts" => [%{"text" => text}]}])

      _other ->
        task
    end
  end

  defp state("pending"), do: "TASK_STATE_SUBMITTED"
  defp state("completed"), do: "TASK_STATE_COMPLETED"
  defp state("failed"), do: "TASK_STATE_FAILED"
  defp state("cancelled"), do: "TASK_STATE_CANCELED"

  defp error(id, reason) do
    {code, message} = error_details(reason)
    %{"jsonrpc" => "2.0", "id" => id, "error" => %{"code" => code, "message" => message}}
  end

  defp error_details(:invalid_request), do: {-32_600, "Invalid request"}
  defp error_details(:unknown_method), do: {-32_601, "Method not found"}
  defp error_details(:unsupported_operation), do: {-32_004, "Operation not supported"}
  defp error_details(:push_not_supported), do: {-32_003, "Push notifications are not supported"}
  defp error_details(:unsupported_content), do: {-32_005, "Only text parts are supported"}
  defp error_details(:version), do: {-32_009, "Version not supported"}
  defp error_details("turn_not_cancelable"), do: {-32_002, "Task is not cancelable"}

  defp error_details(code)
       when code in ["turn_not_found", "room_not_found", "agent_not_found", "forbidden"],
       do: {-32_001, "Task or Agent is unavailable"}

  defp error_details(code) when code in [:invalid_params, "invalid_input", "message_conflict"],
    do: {-32_602, "Invalid params"}

  defp error_details(_other), do: {-32_603, "Link request failed"}
end
