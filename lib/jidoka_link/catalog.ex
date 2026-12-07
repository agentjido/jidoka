defmodule JidokaLink.Catalog do
  @moduledoc false

  alias Jido.Joi
  alias Jido.Signal
  alias Jido.Signal.Catalog, as: SignalCatalog

  alias JidokaLink.Operations.{
    Agents,
    Authentication,
    Chat,
    ChatRooms,
    Discovery,
    Inference,
    Onboarding,
    SubscriptionCommands,
    System,
    TurnHistory
  }

  alias JidokaLink.ChatPostApproval
  alias JidokaLink.Signals.LocalRequest

  @approved_chat_post_grant "chat.post.approved"
  @approved_chat_post %{grant: @approved_chat_post_grant, target: "room_id"}

  # Register features explicitly. Each feature controls which operations it exposes.
  @groups [
    catalog: Discovery,
    agents: Agents,
    authentication: Authentication,
    chat: [Chat, ChatRooms, TurnHistory],
    inference: Inference,
    onboarding: Onboarding,
    subscriptions: SubscriptionCommands,
    system: System
  ]

  @operations for {name, modules} <- @groups,
                  module <- List.wrap(modules),
                  do: {name, module, Code.ensure_compiled!(module).operations()}

  @registered for {name, _module, operations} <- @operations,
                  entry <- Keyword.get(operations, :published, []),
                  do: {name, entry}

  @local_operations for {name, module, operations} <- @operations,
                        {operation, arity} <- Keyword.get(operations, :local, []),
                        do: {"#{name}.#{operation}", {module, operation, arity}}

  @facade_operations for {name, %{facade: {selector, fields}} = entry} <- @registered,
                         do: {{name, selector}, {entry.signal, fields}}

  @local_by_name Map.new(@local_operations)
  @by_facade Map.new(@facade_operations)

  if map_size(@local_by_name) != length(@local_operations) do
    raise ArgumentError, "Duplicate local Link operation name"
  end

  if map_size(@by_facade) != length(@facade_operations) do
    raise ArgumentError, "Duplicate published Link facade selector"
  end

  @published Enum.map(@registered, &elem(&1, 1))
  @by_operation Map.new(@published, &{&1.id, &1.signal})

  if map_size(@by_operation) != length(@published) do
    raise ArgumentError, "Duplicate published Link operation ID"
  end

  @signal_modules [LocalRequest | Enum.map(@published, & &1.signal)]
  @signals SignalCatalog.new!(Enum.map(@signal_modules, &Code.ensure_compiled!/1))
  @local_type LocalRequest.type()
  @by_message Map.new(@published, fn %{signal: module} = entry ->
                {{module.type(), module.dataschema()}, entry}
              end)

  @search_entries Enum.map(@published, fn %{signal: module} = entry ->
                    # Joi builds schemas with atom keys. The Signal codec expects JSON keys.
                    input_schema =
                      module.schema() |> Joi.to_json_schema() |> JSON.encode!() |> JSON.decode!()

                    argument_names = fn schema ->
                      properties = Map.get(schema, "properties", %{})

                      Map.keys(properties) ++
                        Enum.flat_map(properties, fn {_name, field} ->
                          Map.keys(Map.get(field, "properties", %{}))
                        end)
                    end

                    grant_ids =
                      case entry.grant do
                        {_field, choices} -> Map.values(choices)
                        id -> [id]
                      end

                    %{
                      id: entry.id,
                      kind: entry.kind,
                      target: entry.target,
                      grant_ids: grant_ids,
                      events?: entry.events?,
                      # Argument names are searchable, so "schedule" finds its operations.
                      searchable:
                        String.downcase(
                          Enum.join(
                            [entry.id, entry.description | argument_names.(input_schema)],
                            " "
                          )
                        ),
                      summary: %{
                        "id" => entry.id,
                        "kind" => entry.kind,
                        "description" => entry.description,
                        "arguments" =>
                          Map.new(Map.get(input_schema, "properties", %{}), fn {name, schema} ->
                            type = schema["type"] || if(schema["enum"], do: "enum", else: "any")

                            # One level of field names is enough to build a nested argument.
                            case schema["properties"] do
                              %{} = fields when map_size(fields) > 0 ->
                                {name,
                                 "#{type}{#{fields |> Map.keys() |> Enum.sort() |> Enum.join(",")}}"}

                              _none ->
                                {name, type}
                            end
                          end),
                        "required" => Map.get(input_schema, "required", [])
                      },
                      description: %{
                        "id" => entry.id,
                        "kind" => entry.kind,
                        "type" => module.type(),
                        "dataschema" => module.dataschema(),
                        "description" => entry.description,
                        "input_schema" => input_schema
                      }
                    }
                  end)

  @doc "Gets the catalog ID for a Signal."
  def operation_id(%Signal{type: @local_type, data: %{"operation" => id}}) when is_binary(id) do
    if Map.has_key?(@local_by_name, id), do: id
  end

  def operation_id(%Signal{type: type, dataschema: schema})
      when is_binary(type) and is_binary(schema) do
    case Map.fetch(@by_message, {type, schema}) do
      {:ok, %{id: id}} -> id
      :error -> nil
    end
  end

  def operation_id(%Signal{}), do: nil

  @doc false
  def grant_target(@approved_chat_post_grant), do: @approved_chat_post.target

  def grant_target(operation) do
    Enum.find_value(@search_entries, fn entry ->
      if operation in entry.grant_ids, do: entry.target
    end)
  end

  @doc false
  def grant_ids do
    ids = for %{target: target, grant_ids: ids} <- @search_entries, target, id <- ids, do: id
    [@approved_chat_post_grant | ids] |> Enum.uniq() |> Enum.sort()
  end

  @doc false
  def inspect_grant(@approved_chat_post_grant, target, context),
    do: {authorize(@approved_chat_post, context, %{"room_id" => target}), target}

  def inspect_grant(operation, target, context) do
    Enum.find_value(@published, {:error, :unknown_operation}, fn
      %{grant: ^operation, target: :principal} = entry ->
        {_kind, principal} = context.principal
        {authorize(entry, context, %{}), principal}

      %{grant: ^operation, target: field} = entry when is_binary(field) ->
        {authorize(entry, context, %{field => target}), target}

      %{grant: {selector, choices}, target: field} = entry ->
        Enum.find_value(choices, fn {value, grant} ->
          if grant == operation,
            do: {authorize(entry, context, %{selector => value, field => target}), target}
        end)

      _entry ->
        nil
    end)
  end

  @doc "Builds a Signal for the selected operation."
  def request_signal(operation_id, data, source) do
    case Map.fetch(@by_operation, operation_id) do
      {:ok, signal} -> {:ok, new_signal(signal, data, source)}
      :error -> {:error, :unknown_operation}
    end
  end

  @doc "Builds a Link request from the facade selector and arguments."
  def facade_request(group, selector, args) do
    case Map.fetch(@by_facade, {group, selector}) do
      {:ok, {signal, fields}} when length(fields) == length(args) ->
        {:ok, new_signal(signal, Map.new(Enum.zip(fields, args)), "/jidoka/link/local")}

      {:ok, _entry} ->
        {:error, :invalid_input}

      :error ->
        {:error, :unknown_operation}
    end
  end

  defp new_signal(definition, data, source) do
    Signal.new!(definition.type(), data, source: source, dataschema: definition.dataschema())
  end

  @doc false
  def validate_chat_post(signal, context) do
    with {:ok, signal} <- validate(signal),
         "chat.post" <- operation_id(signal),
         :ok <- authorize(@approved_chat_post, context, signal.data) do
      {:ok, signal.data}
    else
      {:error, _reason} = error -> error
      _other -> {:error, :approval_mismatch}
    end
  end

  @doc "Dispatches the Signal to its registered handler."
  def run(signal, access) do
    with :ok <- check_exposure(signal.type, access),
         {:ok, signal} <- validate(signal) do
      execute(signal, access)
    end
  end

  defp check_exposure(@local_type, :in_process), do: :ok
  defp check_exposure(@local_type, _grants), do: {:error, :unknown_operation}
  defp check_exposure(_type, :in_process), do: {:error, :unknown_operation}
  defp check_exposure(_type, %{grants: %MapSet{}}), do: :ok

  defp execute(%{type: @local_type, data: %{"operation" => name, "args" => args}}, :in_process) do
    case Map.fetch(@local_by_name, name) do
      {:ok, {module, operation, arity}} when length(args) == arity ->
        request = if args == [], do: operation, else: List.to_tuple([operation | args])
        {:local_result, module.local(request)}

      {:ok, _entry} ->
        {:error, :invalid_input}

      :error ->
        {:error, :unknown_operation}
    end
  end

  defp execute(signal, context) do
    entry = Map.fetch!(@by_message, {signal.type, signal.dataschema})
    grant = execution_grant(entry, context)

    result =
      with :ok <- check_event_stream(entry, context),
           :ok <- authorize(grant, context, signal.data),
           :ok <- check_approval(context, signal) do
        entry.group.run(entry.handler, signal.data, attach_receipt(context, signal))
      end

    observe_write(entry, grant, signal, context, result)
    result
  end

  defp attach_receipt(%{chat_post_approval: approval} = context, signal) do
    receipt = ChatPostApproval.receipt(approval, signal.id, signal.data)

    receipt =
      case context[:link_turn] do
        %{turn_id: "reply_" <> _ = turn, jido_tool_call_id: id} when is_binary(id) ->
          Map.merge(receipt, %{turn_id: turn, call_id: id})

        _other ->
          receipt
      end

    Map.put(context, :approved_chat_receipt, receipt)
  end

  defp attach_receipt(context, _signal), do: context

  # Successful approved posts save their own receipt with the Chat transaction.
  defp observe_write(%{id: "chat.post"}, _grant, _signal, %{chat_post_approval: _}, {:ok, _}),
    do: :ok

  defp observe_write(
         %{kind: "command"} = entry,
         grant,
         signal,
         %{link_turn: %{turn_id: "reply_" <> _ = turn, jido_tool_call_id: call_id}},
         result
       )
       when is_binary(call_id) do
    {status, message_id, reason} =
      case result do
        {:ok, %{"message_id" => id}} -> {:ok, id, nil}
        {:ok, _result} -> {:ok, nil, nil}
        {:error, %{"code" => code}} -> {:error, nil, code}
        {:error, code} when is_atom(code) -> {:error, nil, code}
        _other -> {:error, nil, :operation_failed}
      end

    :telemetry.execute(
      [:jidoka, :link, :write, :result],
      %{system_time: Elixir.System.system_time()},
      %{
        turn_id: turn,
        call_id: call_id,
        link_request_id: signal.id,
        name: entry.id,
        target_id: signal.data[grant.target],
        grant: grant_id(grant.grant, signal.data),
        status: status,
        message_id: message_id,
        reason: reason
      }
    )
  end

  defp observe_write(_entry, _grant, _signal, _context, _result), do: :ok

  defp execution_grant(%{id: "chat.post"}, %{chat_post_approval: _approval}),
    do: @approved_chat_post

  defp execution_grant(entry, _context), do: entry

  defp check_approval(%{chat_post_approval: approval} = context, signal) do
    ChatPostApproval.check(approval, operation_id(signal), context, signal.data)
  end

  defp check_approval(_context, _signal), do: :ok

  @doc "Finds operations that match the query and grants."
  def search(input, %{grants: grants} = context) do
    kind = input["kind"]
    view = if input["detail"] == "summary", do: :summary, else: :description
    terms = input |> Map.get("text", "") |> String.downcase() |> String.split()

    authorized_ids =
      for {id, target} <- grants, is_binary(target) and target != "", into: MapSet.new(), do: id

    items =
      for entry <- @search_entries,
          kind == nil or kind == entry.kind,
          check_event_stream(entry, context) == :ok,
          discoverable?(entry, context, authorized_ids),
          Enum.all?(terms, &String.contains?(entry.searchable, &1)),
          do: Map.fetch!(entry, view)

    {:ok, %{"items" => items}}
  end

  defp discoverable?(%{target: nil}, _context, _authorized_ids), do: true

  defp discoverable?(%{target: :principal, grant_ids: [id]}, context, _authorized_ids),
    do: principal_granted?(context, id)

  defp discoverable?(entry, _context, authorized_ids),
    do: Enum.any?(entry.grant_ids, &MapSet.member?(authorized_ids, &1))

  defp check_event_stream(%{events?: true}, %{event_stream: stream}) when is_pid(stream), do: :ok
  defp check_event_stream(%{events?: true}, _context), do: {:error, :forbidden}
  defp check_event_stream(_entry, _context), do: :ok

  defp validate(signal) do
    case SignalCatalog.validate(@signals, signal) do
      {:ok, valid} ->
        {:ok, valid}

      {:error, %{details: %{code: :invalid_envelope}}} ->
        {:error, :invalid_signal}

      {:error, %{details: %{code: code}}} when code in [:unknown_type, :unknown_dataschema] ->
        {:error, :unknown_operation}

      {:error, _reason} ->
        {:error, :invalid_input}
    end
  end

  defp authorize(%{target: nil}, _context, _input), do: :ok

  defp authorize(%{target: :principal, grant: id}, context, _input) do
    if principal_granted?(context, id), do: :ok, else: {:error, :forbidden}
  end

  defp authorize(%{grant: grant, target: target}, %{grants: grants}, input) do
    case input do
      %{^target => value} when is_binary(value) and value != "" ->
        id = grant_id(grant, input)

        if is_binary(id) and MapSet.member?(grants, {id, value}),
          do: :ok,
          else: {:error, :forbidden}

      _input ->
        {:error, :invalid_input}
    end
  end

  defp principal_granted?(%{principal: {_kind, id}, grants: grants}, operation),
    do: MapSet.member?(grants, {operation, id})

  defp grant_id({field, choices}, input), do: Map.get(choices, input[field])
  defp grant_id(id, _input), do: id
end
