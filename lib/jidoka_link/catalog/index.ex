defmodule JidokaLink.Catalog.Index do
  @moduledoc false

  alias Jido.Joi
  alias Jido.Signal.Catalog, as: SignalCatalog
  alias JidokaLink.Signals.LocalRequest

  @doc "Indexes published operations by ID and Signal schema for dispatch and search."
  def new!(published) do
    by_operation = Map.new(published, &{&1.id, &1})

    if map_size(by_operation) != length(published) do
      duplicate = Enum.find(Enum.frequencies_by(published, & &1.id), fn {_id, n} -> n > 1 end)
      raise ArgumentError, "Duplicate published Link operation ID #{inspect(elem(duplicate, 0))}"
    end

    modules = [LocalRequest | Enum.map(published, & &1.signal)]
    signals = SignalCatalog.new!(Enum.map(modules, &Code.ensure_compiled!/1))

    %{
      published: published,
      by_operation: by_operation,
      by_message: Map.new(published, &{{&1.signal.type(), &1.signal.dataschema()}, &1}),
      signals: signals,
      search_entries: Enum.map(published, &search_entry/1)
    }
  end

  defp search_entry(%{signal: module} = entry) do
    # Joi builds schemas with atom keys. The Signal codec expects JSON keys.
    input_schema = module.schema() |> Joi.to_json_schema() |> JSON.encode!() |> JSON.decode!()
    {properties, required} = arguments(input_schema)

    argument_names =
      Map.keys(properties) ++
        Enum.flat_map(properties, fn {_name, field} ->
          Map.keys(Map.get(field, "properties", %{}))
        end)

    grant_ids =
      case entry.grant do
        {_field, choices} -> Map.values(choices)
        id -> [id]
      end

    %{
      kind: entry.kind,
      target: entry.target,
      grant_ids: grant_ids,
      events?: entry.events?,
      transports: entry.transports,
      # Argument names are searchable, so "schedule" finds its operations.
      searchable: String.downcase(Enum.join([entry.id, entry.description | argument_names], " ")),
      summary: %{
        "id" => entry.id,
        "kind" => entry.kind,
        "description" => entry.description,
        "arguments" =>
          Map.new(properties, fn {name, schema} -> {name, argument_type(schema)} end),
        "required" => required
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
  end

  # Search all event variants. Only shared requirements apply to every request.
  defp arguments(%{"anyOf" => [first | rest]}) do
    Enum.reduce(rest, arguments(first), fn variant, {fields, required} ->
      {more, keys} = arguments(variant)
      {Map.merge(fields, more), Enum.filter(required, &(&1 in keys))}
    end)
  end

  defp arguments(schema),
    do: {Map.get(schema, "properties", %{}), Map.get(schema, "required", [])}

  defp argument_type(%{"const" => value}) when is_binary(value), do: "string"

  defp argument_type(schema) do
    type = schema["type"] || if(schema["enum"], do: "enum", else: "any")

    # One level of field names is enough to build a nested argument.
    case schema["properties"] do
      %{} = fields when map_size(fields) > 0 ->
        "#{type}{#{fields |> Map.keys() |> Enum.sort() |> Enum.join(",")}}"

      _none ->
        type
    end
  end
end
