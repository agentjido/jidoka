defmodule Jidoka.Capabilities.AgentDocuments do
  @moduledoc "Builds independent Agent documents from Agent Definitions."

  alias Jido.Agent
  alias Jidoka.Capabilities.{AgentSelection, Catalog, Codec}

  @allowed_agent_keys [:capabilities, :description, :id, :model, :name, :prompt, :version]

  @doc "Lists Agent Definitions that can create durable Agents."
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

  @doc "Copies one Agent Definition into a new Agent document."
  @spec instantiate(String.t(), map() | keyword(), Catalog.server()) ::
          {:ok, map()} | {:error, term()}
  def instantiate(definition_id, attrs, server \\ Catalog)

  def instantiate(definition_id, attrs, server) when is_binary(definition_id) do
    with {:ok, attrs} <- agent_attributes(attrs),
         {:ok, {_vsn, target}} <- definition_target(definition_id, attrs, server),
         {:ok, definition} <-
           AgentSelection.apply(target.definition(), Map.get(attrs, :capabilities, []), server),
         {:ok, definition_document} <- Codec.encode_agent(definition, server),
         {:ok, definition_document} <- put_model(definition_document, Map.get(attrs, :model)),
         {:ok, definition_document} <- put_prompt(definition_document, Map.get(attrs, :prompt)),
         {:ok, definition} <- Codec.decode_agent(definition_document, server),
         {:ok, agent} <- Agent.instantiate(definition, id: Map.get(attrs, :id)),
         {:ok, initial_state} <- json_safe(agent.state) do
      {:ok,
       %{
         "type" => "jidoka.agent",
         "version" => 1,
         "id" => Map.get(attrs, :id),
         "name" => Map.get(attrs, :name) || definition.name,
         "description" => Map.get(attrs, :description) || definition.description,
         "initial_state" => initial_state,
         "definition" => definition_document
       }}
    end
  end

  def instantiate(_definition_id, _attrs, _server), do: {:error, :invalid_agent}

  defp definition_target(definition_id, attrs, server) do
    candidates =
      :agent
      |> Catalog.list(server)
      |> Enum.filter(fn {{id, _vsn}, _entry} -> id == definition_id end)

    case Map.get(attrs, :version) do
      nil ->
        case List.last(candidates) do
          {{^definition_id, vsn}, {:agent, target}} -> {:ok, {vsn, target}}
          nil -> {:error, :unknown_agent_capability}
        end

      vsn when is_integer(vsn) and vsn > 0 ->
        case Enum.find(candidates, fn {{_id, version}, _entry} -> version == vsn end) do
          {{^definition_id, ^vsn}, {:agent, target}} -> {:ok, {vsn, target}}
          nil -> {:error, :unknown_agent_capability}
        end

      _version ->
        {:error, :invalid_agent}
    end
  end

  defp agent_attributes(attrs) when is_list(attrs) do
    if Keyword.keyword?(attrs),
      do: agent_attributes(Map.new(attrs)),
      else: {:error, :invalid_agent}
  end

  defp agent_attributes(attrs) when is_map(attrs) and not is_struct(attrs) do
    attrs = Map.new(attrs, fn {key, value} -> {normalize_key(key), value} end)

    with true <- Enum.all?(Map.keys(attrs), &(&1 in @allowed_agent_keys)),
         true <- valid_agent_id?(Map.get(attrs, :id)),
         true <- is_list(Map.get(attrs, :capabilities, [])),
         {:ok, name} <- optional_string(Map.get(attrs, :name), 200),
         {:ok, description} <- optional_string(Map.get(attrs, :description), 500),
         {:ok, prompt} <- optional_string(Map.get(attrs, :prompt), 8_000) do
      {:ok,
       attrs
       |> Map.put(:name, name)
       |> Map.put(:description, description)
       |> Map.put(:prompt, prompt)}
    else
      _other -> {:error, :invalid_agent}
    end
  end

  defp agent_attributes(_attrs), do: {:error, :invalid_agent}

  defp put_model(document, nil), do: {:ok, document}

  defp put_model(document, model) when is_binary(model) and model != "" do
    path = ["definition", "plugins", Access.at(0), "data", "config"]

    case get_in(document, path) do
      config when is_map(config) -> {:ok, put_in(document, path, Map.put(config, "model", model))}
      _value -> {:error, :agent_capability_has_no_model}
    end
  end

  defp put_model(_document, _model), do: {:error, :invalid_agent}

  defp put_prompt(document, nil), do: {:ok, document}

  defp put_prompt(document, prompt) when is_binary(prompt) and prompt != "" do
    path = ["definition", "plugins", Access.at(0), "data", "config"]

    case get_in(document, path) do
      config when is_map(config) ->
        {:ok, put_in(document, path, Map.put(config, "instructions", prompt))}

      _value ->
        {:error, :agent_capability_has_no_prompt}
    end
  end

  defp put_prompt(_document, _prompt), do: {:error, :invalid_agent}

  defp normalize_key("capabilities"), do: :capabilities
  defp normalize_key("description"), do: :description
  defp normalize_key("id"), do: :id
  defp normalize_key("model"), do: :model
  defp normalize_key("name"), do: :name
  defp normalize_key("prompt"), do: :prompt
  defp normalize_key("version"), do: :version
  defp normalize_key(key), do: key

  defp valid_agent_id?(id) when is_binary(id) and byte_size(id) <= 64,
    do: Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id)

  defp valid_agent_id?(_id), do: false

  defp optional_string(nil, _max_length), do: {:ok, nil}

  defp optional_string(value, max_length) when is_binary(value) do
    value = String.trim(value)
    if byte_size(value) <= max_length, do: {:ok, value}, else: {:error, :invalid_agent}
  end

  defp optional_string(_value, _max_length), do: {:error, :invalid_agent}

  defp json_safe(value) do
    with {:ok, json} <- Jason.encode(value), do: Jason.decode(json)
  end
end
