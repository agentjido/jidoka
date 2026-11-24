defmodule JidokaLink.Catalog do
  @moduledoc false

  alias Jido.Joi
  alias Jido.Signal
  alias Jido.Signal.Catalog, as: SignalCatalog

  alias JidokaLink.Operations.{
    Agents,
    Authentication,
    Discovery,
    Inference,
    Onboarding,
    System
  }

  alias JidokaLink.Signals.LocalRequest

  # Register features explicitly. Each feature controls which operations it exposes.
  @groups [
    catalog: Discovery,
    agents: Agents,
    authentication: Authentication,
    inference: Inference,
    onboarding: Onboarding,
    system: System
  ]

  @operations Enum.map(@groups, fn {name, module} ->
                {name, module, Code.ensure_compiled!(module).operations()}
              end)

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

                    %{
                      id: entry.id,
                      kind: entry.kind,
                      target: entry.target,
                      searchable: String.downcase(entry.id <> " " <> entry.description),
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

  def facade_request(group, selector, args) do
    case Map.fetch(@by_facade, {group, selector}) do
      {:ok, {signal, fields}} when length(fields) == length(args) ->
        {:ok,
         Signal.new!(signal.type(), Map.new(Enum.zip(fields, args)),
           source: "/jidoka/link/local",
           dataschema: signal.dataschema()
         )}

      {:ok, _entry} ->
        {:error, :invalid_input}

      :error ->
        {:error, :unknown_operation}
    end
  end

  def run(signal, access) do
    with :ok <- check_exposure(signal.type, access),
         {:ok, signal} <- validate(signal) do
      execute(signal, access)
    end
  end

  defp check_exposure(@local_type, :in_process), do: :ok
  defp check_exposure(@local_type, _grants), do: {:error, :unknown_operation}
  defp check_exposure(_type, :in_process), do: {:error, :unknown_operation}
  defp check_exposure(_type, %MapSet{}), do: :ok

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

  defp execute(signal, grants) do
    entry = Map.fetch!(@by_message, {signal.type, signal.dataschema})

    with :ok <- authorize(entry, grants, signal.data) do
      entry.group.run(entry.handler, signal.data, grants)
    end
  end

  def search(input, grants) do
    kind = input["kind"]
    terms = input |> Map.get("text", "") |> String.downcase() |> String.split()

    authorized_ids =
      for {id, target} <- grants, is_binary(target) and target != "", into: MapSet.new(), do: id

    items =
      for entry <- @search_entries,
          kind == nil or kind == entry.kind,
          is_nil(entry.target) or MapSet.member?(authorized_ids, entry.id),
          Enum.all?(terms, &String.contains?(entry.searchable, &1)),
          do: entry.description

    {:ok, %{"items" => items}}
  end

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

  defp authorize(%{target: nil}, _grants, _input), do: :ok

  defp authorize(%{id: id, target: target}, grants, input) do
    case input do
      %{^target => value} when is_binary(value) and value != "" ->
        if MapSet.member?(grants, {id, value}), do: :ok, else: {:error, :forbidden}

      _input ->
        {:error, :invalid_input}
    end
  end
end
