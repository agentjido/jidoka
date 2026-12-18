defmodule JidokaLink.Catalog.HostOperations do
  @moduledoc false

  alias Jido.{Joi, Signal}

  @doc "Validates host operation modules and rejects reserved operation IDs."
  def load!(modules, reserved) when is_list(modules) do
    {entries, _modules} =
      Enum.map_reduce(modules, MapSet.new(), fn
        {module, [transports: transports]}, seen when is_atom(module) ->
          if MapSet.member?(seen, module),
            do: raise(ArgumentError, "Duplicate host Link module #{inspect(module)}")

          {entries!(module, transports), MapSet.put(seen, module)}

        other, _seen ->
          raise ArgumentError,
                "Expected {module, transports: [...]} in :link_operation_modules, got #{inspect(other)}"
      end)

    entries = List.flatten(entries)
    legacy = Application.get_env(:jidoka, :lua_operations, %{})

    if entries != [] and Map.has_key?(legacy, "link.catalog.search") do
      raise ArgumentError,
            "Legacy Lua operation \"link.catalog.search\" conflicts with Link discovery"
    end

    for entry <- entries do
      if MapSet.member?(reserved, entry.id) or Map.has_key?(legacy, entry.id) do
        raise ArgumentError, "Host Link operation ID #{inspect(entry.id)} is already in use"
      end

      entry
    end
  end

  def load!(_modules, _reserved),
    do: raise(ArgumentError, ":link_operation_modules must be a list")

  defp entries!(module, transports) do
    unless transports in [[:lua], [:link], [:lua, :link], [:link, :lua]] do
      raise ArgumentError, "Invalid transports for #{inspect(module)}. Use :lua, :link, or both"
    end

    unless Code.ensure_loaded?(module) and function_exported?(module, :operations, 0) and
             function_exported?(module, :run, 3) do
      raise ArgumentError,
            "Host Link module #{inspect(module)} must export operations/0 and run/3"
    end

    case module.operations() do
      [published: [_first | _rest] = entries] ->
        Enum.map(entries, fn entry ->
          validate_entry!(module, entry)
          Map.put(entry, :transports, transports)
        end)

      _operations ->
        raise ArgumentError,
              "#{inspect(module)}.operations/0 must return a nonempty published list"
    end
  end

  defp validate_entry!(module, %{
         id: id,
         grant: id,
         group: module,
         kind: kind,
         version: version,
         signal: signal,
         handler: handler,
         description: description,
         target: :principal,
         events?: false,
         facade: nil
       })
       when is_binary(id) and id != "" and kind in ["query", "command"] and
              is_integer(version) and version > 0 and is_atom(handler) and
              is_binary(description) and description != "" do
    validate_signal!(signal, kind, id, version)
  end

  defp validate_entry!(module, entry) do
    id = if is_map(entry), do: Map.get(entry, :id)

    raise ArgumentError,
          "Invalid host Link operation #{inspect(id)} in #{inspect(module)}. " <>
            "Use JidokaLink.Operation.published/3 with target: :principal and the default grant"
  end

  defp validate_signal!(signal, kind, id, version) do
    unless Signal.defined?(signal) and signal.type() == "jidoka.link.#{kind}.#{id}" and
             signal.dataschema() == "urn:jidoka:link:#{id}:#{version}" and
             object_schema?(Joi.to_json_schema(signal.schema())) do
      raise ArgumentError,
            "Invalid Signal definition or object schema for host Link operation #{inspect(id)}"
    end
  end

  defp object_schema?(%{type: :object} = schema),
    do: Enum.all?(Map.keys(Map.get(schema, :properties, %{})), &is_binary/1)

  defp object_schema?(_schema), do: false

  @doc "Builds per-Agent grants for operations published to Lua."
  def lua_grants!(grants, host) when is_map(grants) do
    lua_ids = for entry <- host, :lua in entry.transports, into: MapSet.new(), do: entry.id

    Map.new(grants, fn
      {id, names} when is_binary(id) and id != "" and is_list(names) ->
        grants =
          agent_grants!(names, id, lua_ids)

        {id, grants}

      _entry ->
        raise ArgumentError,
              ":lua_link_grants must map Agent IDs to lists of Lua Link operation IDs"
    end)
  end

  def lua_grants!(_grants, _host), do: raise(ArgumentError, ":lua_link_grants must be a map")

  defp agent_grants!(names, id, lua_ids) do
    MapSet.new(names, fn name ->
      unless MapSet.member?(lua_ids, name) do
        raise ArgumentError,
              "Unknown Lua Link operation #{inspect(name)} in grants for Agent #{inspect(id)}"
      end

      {name, id}
    end)
  end
end
