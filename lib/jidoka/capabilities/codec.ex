defmodule Jidoka.Capabilities.Codec do
  @moduledoc "Trusted Agent definition encoding and public operation projection."

  alias Jido.Agent
  alias Jido.Authoring.Registry, as: AuthoringRegistry
  alias Jidoka.Capabilities.Catalog

  @spec decode_agent(map(), Catalog.server()) :: {:ok, Agent.definition()} | {:error, term()}
  def decode_agent(document, server \\ Catalog)

  def decode_agent(document, server) when is_map(document) and not is_struct(document) do
    with {:ok, document} <- prepare_codec_document(document),
         {:ok, json} <- Jason.encode(document) do
      Jido.Authoring.decode_json(json,
        registry: Catalog.registry(server),
        codec: Jido.Agent.Codec
      )
    end
  end

  def decode_agent(_document, _server), do: {:error, :invalid_agent_definition_document}

  @spec encode_agent(Agent.definition(), Catalog.server()) :: {:ok, map()} | {:error, term()}
  def encode_agent(definition, server \\ Catalog)

  def encode_agent(%Agent{} = definition, server) do
    with :ok <- portable_definition(definition),
         {:ok, json} <-
           Jido.Authoring.encode_json(definition,
             registry: Catalog.registry(server),
             codec: Jido.Agent.Codec
           ),
         {:ok, document} <- Jason.decode(json),
         {:ok, document} <- remove_codec_topology(document) do
      {:ok, document}
    end
  end

  def encode_agent(_definition, _server), do: {:error, :invalid_agent_definition}

  @spec operation(map()) :: {:ok, map()} | {:error, term()}
  def operation(%{path: path, handler: %{kind: kind, target: target}, defaults: defaults})
      when is_binary(path) and kind in [:action, :flow] and is_atom(target) do
    with {:ok, reference} <-
           AuthoringRegistry.encode_reference(Catalog.registry(), kind, target),
         true <- function_exported?(target, :authoring_contract, 0),
         contract <- target.authoring_contract(),
         {:ok, defaults} <- json_safe(defaults) do
      {:ok,
       %{
         "kind" => Atom.to_string(kind),
         "signal_type" => path,
         "target_id" => reference["id"],
         "target_version" => reference["vsn"],
         "name" => contract["name"],
         "description" => contract["description"],
         "input_schema" => contract["input_schema"],
         "output_schema" => contract["output_schema"],
         "defaults" => defaults,
         "priority" => 0
       }}
    else
      false -> {:error, {:invalid_capability_target, target}}
      {:error, _reason} = error -> error
    end
  end

  def operation(_route), do: {:error, :invalid_agent_route}

  @spec normalize_agent_input(Agent.definition(), String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  def normalize_agent_input(%Agent{routes: routes}, signal_type, input)
      when is_binary(signal_type) and is_map(input) and not is_struct(input) do
    with {:ok, route} <- fetch_route(routes, signal_type),
         %{target: target} <- route.handler,
         true <- function_exported?(target, :schema, 0),
         {:ok, normalized} <- normalize_object(input, target.schema()) do
      {:ok, normalized}
    else
      false -> {:error, :invalid_capability_target}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_agent_route}
    end
  end

  def normalize_agent_input(_definition, _signal_type, _input),
    do: {:error, :invalid_agent_input}

  def json_schema(%Agent{} = definition) do
    definition
    |> Agent.schema()
    |> Zoi.to_json_schema()
    |> json_safe()
  rescue
    ArgumentError ->
      {:ok,
       %{
         "$schema" => "https://json-schema.org/draft/2020-12/schema",
         "type" => "object",
         "description" => "Runtime state is managed by the trusted Agent module."
       }}
  end

  defp fetch_route(routes, signal_type) do
    case Enum.find(routes, &(&1.path == signal_type)) do
      nil -> {:error, :unknown_signal_type}
      route -> {:ok, route}
    end
  end

  defp normalize_object(input, %Zoi.Types.Map{fields: fields}) do
    keys = Map.new(fields, fn {key, _schema} -> {to_string(key), key} end)

    Enum.reduce_while(input, {:ok, %{}}, fn {key, value}, {:ok, normalized} ->
      public_key = if is_atom(key), do: Atom.to_string(key), else: key

      case Map.fetch(keys, public_key) do
        {:ok, trusted_key} -> {:cont, {:ok, Map.put(normalized, trusted_key, value)}}
        :error -> {:halt, {:error, {:unknown_agent_input, public_key}}}
      end
    end)
  end

  defp normalize_object(_input, _schema), do: {:error, :invalid_agent_input_schema}

  defp prepare_codec_document(%{"definition" => fields} = document) when is_map(fields) do
    cond do
      Map.has_key?(fields, "topology") ->
        {:error, :agent_topology_not_supported}

      Map.has_key?(Agent.__struct__(), :topology) ->
        {:ok, %{document | "definition" => Map.put(fields, "topology", empty_codec_topology())}}

      true ->
        {:ok, document}
    end
  end

  defp prepare_codec_document(document), do: {:ok, document}

  defp portable_definition(%Agent{} = definition) do
    case Map.fetch(definition, :topology) do
      :error -> :ok
      {:ok, topology} when topology == %{agents: [], connections: []} -> :ok
      {:ok, _topology} -> {:error, :agent_topology_not_supported}
    end
  end

  defp remove_codec_topology(%{"definition" => fields} = document) when is_map(fields) do
    case Map.pop(fields, "topology") do
      {nil, fields} ->
        {:ok, %{document | "definition" => fields}}

      {%{"agents" => [], "connections" => []}, fields} ->
        {:ok, %{document | "definition" => fields}}

      {_topology, _fields} ->
        {:error, :agent_topology_not_supported}
    end
  end

  defp remove_codec_topology(document), do: {:ok, document}
  defp empty_codec_topology, do: %{"agents" => [], "connections" => []}

  defp json_safe(value) do
    with {:ok, json} <- Jason.encode(value), do: Jason.decode(json)
  end
end
