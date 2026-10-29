defmodule Jidoka.Capabilities.AgentDocuments do
  @moduledoc "Builds Actor documents from Agent definitions in the capability Catalog."

  alias Jido.Agent
  alias Jidoka.Capabilities.{Catalog, Codec}

  @allowed_instance_keys [:description, :id, :model, :name, :version]

  @doc "Lists Agent definitions that can create durable Actors."
  @spec list(Catalog.server()) :: [map()]
  def list(server \\ Catalog) do
    Catalog.list(:agent, server)
    |> Enum.map(fn {{id, vsn}, {:agent, target}} ->
      definition = target.definition()

      %{
        "id" => id,
        "vsn" => vsn,
        "name" => definition.name,
        "description" => definition.description
      }
    end)
  end

  @doc "Builds one Actor document from a Catalog Agent definition."
  @spec instantiate(String.t(), map() | keyword(), Catalog.server()) ::
          {:ok, map()} | {:error, term()}
  def instantiate(agent_id, attrs, server \\ Catalog)

  def instantiate(agent_id, attrs, server) when is_binary(agent_id) do
    with {:ok, attrs} <- instance_attributes(attrs),
         {:ok, {_vsn, target}} <- agent_target(agent_id, attrs, server),
         {:ok, definition_document} <- Codec.encode_agent(target.definition()),
         {:ok, definition_document} <- put_model(definition_document, Map.get(attrs, :model)),
         {:ok, definition} <- Codec.decode_agent(definition_document),
         {:ok, instance} <- Agent.instantiate(definition, id: Map.get(attrs, :id)),
         {:ok, initial_state} <- json_safe(instance.state) do
      {:ok,
       %{
         "type" => "jidoka.actor",
         "version" => 1,
         "id" => Map.get(attrs, :id),
         "name" => Map.get(attrs, :name) || definition.name,
         "description" => Map.get(attrs, :description) || definition.description,
         "initial_state" => initial_state,
         "definition" => definition_document
       }}
    end
  end

  def instantiate(_agent_id, _attrs, _server), do: {:error, :invalid_agent_instance}

  defp agent_target(agent_id, attrs, server) do
    candidates =
      :agent
      |> Catalog.list(server)
      |> Enum.filter(fn {{id, _vsn}, _entry} -> id == agent_id end)

    case Map.get(attrs, :version) do
      nil ->
        case List.last(candidates) do
          {{^agent_id, vsn}, {:agent, target}} -> {:ok, {vsn, target}}
          nil -> {:error, :unknown_agent_capability}
        end

      vsn when is_integer(vsn) and vsn > 0 ->
        case Enum.find(candidates, fn {{_id, version}, _entry} -> version == vsn end) do
          {{^agent_id, ^vsn}, {:agent, target}} -> {:ok, {vsn, target}}
          nil -> {:error, :unknown_agent_capability}
        end

      _version ->
        {:error, :invalid_agent_instance}
    end
  end

  defp instance_attributes(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs),
      do: instance_attributes(Map.new(attrs)),
      else: {:error, :invalid_agent_instance}
  end

  defp instance_attributes(attrs) when is_map(attrs) and not is_struct(attrs) do
    attrs = Map.new(attrs, fn {key, value} -> {normalize_key(key), value} end)

    cond do
      not Enum.all?(Map.keys(attrs), &(&1 in @allowed_instance_keys)) ->
        {:error, :invalid_agent_instance}

      not valid_actor_id?(Map.get(attrs, :id)) ->
        {:error, :invalid_agent_instance}

      not optional_string?(Map.get(attrs, :name), 200) ->
        {:error, :invalid_agent_instance}

      not optional_string?(Map.get(attrs, :description), 500) ->
        {:error, :invalid_agent_instance}

      true ->
        {:ok, attrs}
    end
  end

  defp instance_attributes(_attrs), do: {:error, :invalid_agent_instance}

  defp put_model(document, nil), do: {:ok, document}

  defp put_model(document, model) when is_binary(model) and model != "" do
    path = ["definition", "plugins", Access.at(0), "data", "config"]

    case get_in(document, path) do
      config when is_map(config) -> {:ok, put_in(document, path, Map.put(config, "model", model))}
      _value -> {:error, :agent_capability_has_no_model}
    end
  end

  defp put_model(_document, _model), do: {:error, :invalid_agent_instance}

  defp normalize_key("description"), do: :description
  defp normalize_key("id"), do: :id
  defp normalize_key("model"), do: :model
  defp normalize_key("name"), do: :name
  defp normalize_key("version"), do: :version
  defp normalize_key(key), do: key

  defp valid_actor_id?(id) when is_binary(id) and byte_size(id) <= 64,
    do: Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id)

  defp valid_actor_id?(_id), do: false

  defp optional_string?(nil, _max_length), do: true

  defp optional_string?(value, max_length),
    do: is_binary(value) and byte_size(value) <= max_length

  defp json_safe(value) do
    with {:ok, json} <- Jason.encode(value), do: Jason.decode(json)
  end
end
