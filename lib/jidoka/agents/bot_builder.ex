defmodule Jidoka.Agents.BotBuilder do
  @moduledoc """
  Validates and saves one catalog-backed AI bot.

  The command accepts transport-neutral string-keyed data. It resolves only
  trusted Catalog choices and writes the normal Agent document through the
  public Agents API.
  """

  alias Jidoka.{Agents, Capabilities}

  @fields ~w(id name description prompt model definition_id capabilities desired_state activation)
  @model_pattern ~r/^[A-Za-z0-9][A-Za-z0-9._-]*:[^\s:][^\s]{0,220}$/

  @type field_errors :: %{optional(String.t()) => [String.t()]}
  @type error :: %{required(:code) => atom(), required(:fields) => field_errors()}

  @doc "Returns current trusted choices for the bot builder."
  @spec options() :: map()
  def options do
    manifests = Capabilities.library()

    %{
      "definitions" =>
        manifests
        |> Enum.filter(fn manifest ->
          manifest["kind"] == "agent" and "ai" in manifest["tags"] and
            manifest["readiness"]["available"]
        end)
        |> Enum.map(&put_selection_key/1),
      "capabilities" =>
        manifests
        |> Enum.filter(fn manifest ->
          manifest["assignable_to_agent"] and manifest["readiness"]["available"]
        end)
        |> Enum.map(&put_selection_key/1),
      "desired_states" => ["disabled", "enabled"],
      "activations" => ["lazy", "eager"]
    }
  end

  @doc "Validates, creates, and optionally enables one bot."
  @spec create(map()) :: {:ok, Agents.agent_view()} | {:error, error()}
  def create(params) when is_map(params) and not is_struct(params) do
    with {:ok, values} <- validate(params),
         {:ok, document} <- instantiate(values),
         {:ok, agent} <- save(document, values) do
      {:ok, agent}
    else
      {:error, %{code: _code, fields: _fields}} = error -> error
    end
  end

  def create(_params), do: {:error, invalid(%{"base" => ["Use an object for bot data."]})}

  @doc "Validates builder data without writing an Agent."
  @spec validate(map()) :: {:ok, map()} | {:error, error()}
  def validate(params) when is_map(params) and not is_struct(params) do
    params = normalize_keys(params)

    if Enum.any?(Map.keys(params), &(&1 not in @fields)) do
      {:error, invalid(%{"base" => ["Remove unknown bot fields."]})}
    else
      values = %{
        "id" => trimmed(params["id"]),
        "name" => trimmed(params["name"]),
        "description" => optional_trimmed(params["description"]),
        "prompt" => trimmed(params["prompt"]),
        "model" => trimmed(params["model"]),
        "definition_id" => trimmed(params["definition_id"]),
        "capabilities" => capability_values(params["capabilities"]),
        "desired_state" => trimmed(params["desired_state"]),
        "activation" => trimmed(params["activation"])
      }

      case field_errors(values, options()) do
        errors when map_size(errors) == 0 -> {:ok, values}
        errors -> {:error, invalid(errors)}
      end
    end
  end

  def validate(_params), do: {:error, invalid(%{"base" => ["Use an object for bot data."]})}

  defp instantiate(values) do
    {definition_id, definition_vsn} = parse_selection_key(values["definition_id"])

    attrs = %{
      id: values["id"],
      name: values["name"],
      description: empty_to_nil(values["description"]),
      prompt: values["prompt"],
      model: values["model"],
      version: definition_vsn,
      capabilities:
        Enum.map(values["capabilities"], fn selection ->
          {id, vsn} = parse_selection_key(selection)
          %{"id" => id, "vsn" => vsn}
        end)
    }

    case Agents.instantiate(definition_id, attrs) do
      {:ok, document} -> {:ok, document}
      {:error, reason} -> {:error, instantiate_error(reason)}
    end
  end

  defp save(document, values) do
    opts = [activation: activation(values["activation"])]

    result =
      if values["desired_state"] == "enabled",
        do: Agents.create_and_enable(document, opts),
        else: Agents.create(document, opts)

    case result do
      {:ok, agent} -> {:ok, agent}
      {:error, reason} -> {:error, command_error(reason)}
    end
  end

  defp field_errors(values, choices) do
    %{}
    |> put_error("id", valid_id?(values["id"]), "Use 1 to 64 lowercase letters, numbers, _ or -.")
    |> put_error("name", sized?(values["name"], 1, 200), "Use 1 to 200 characters.")
    |> put_error(
      "description",
      sized?(values["description"], 0, 500),
      "Use at most 500 characters."
    )
    |> put_error("prompt", sized?(values["prompt"], 1, 8_000), "Use 1 to 8000 characters.")
    |> put_error("model", valid_model?(values["model"]), "Use a provider:model identifier.")
    |> put_error(
      "definition_id",
      choice?(choices["definitions"], values["definition_id"]),
      "Select an available bot definition."
    )
    |> put_error(
      "capabilities",
      capabilities_valid?(choices["capabilities"], values["capabilities"]),
      "Select only available Catalog capabilities."
    )
    |> put_error(
      "desired_state",
      values["desired_state"] in choices["desired_states"],
      "Select enabled or disabled."
    )
    |> put_error(
      "activation",
      values["activation"] in choices["activations"],
      "Select lazy or eager activation."
    )
  end

  defp put_error(errors, _field, true, _message), do: errors
  defp put_error(errors, field, false, message), do: Map.put(errors, field, [message])

  defp choice?(choices, value), do: Enum.any?(choices, &(&1["selection_key"] == value))

  defp capabilities_valid?(_choices, values) when not is_list(values), do: false

  defp capabilities_valid?(choices, values) do
    available = MapSet.new(choices, & &1["selection_key"])
    values == Enum.uniq(values) and Enum.all?(values, &MapSet.member?(available, &1))
  end

  defp valid_id?(value) when is_binary(value) and byte_size(value) in 1..64,
    do: Regex.match?(~r/^[a-z][a-z0-9_-]*$/, value)

  defp valid_id?(_value), do: false

  defp valid_model?(value) when is_binary(value), do: Regex.match?(@model_pattern, value)
  defp valid_model?(_value), do: false

  defp sized?(value, minimum, maximum) when is_binary(value),
    do: byte_size(value) in minimum..maximum

  defp sized?(_value, _minimum, _maximum), do: false

  defp capability_values(nil), do: []

  defp capability_values(values) when is_list(values) do
    Enum.map(values, &trimmed/1)
  end

  defp capability_values(value) when is_binary(value), do: [String.trim(value)]
  defp capability_values(_value), do: :invalid

  defp normalize_keys(params) do
    Map.new(params, fn
      {key, value} when is_atom(key) -> {Atom.to_string(key), value}
      {key, value} -> {key, value}
    end)
  end

  defp trimmed(value) when is_binary(value), do: String.trim(value)
  defp trimmed(_value), do: nil
  defp optional_trimmed(nil), do: ""
  defp optional_trimmed(value), do: trimmed(value)
  defp empty_to_nil(""), do: nil
  defp empty_to_nil(value), do: value
  defp activation("lazy"), do: :lazy
  defp activation("eager"), do: :eager

  defp put_selection_key(manifest) do
    Map.put(manifest, "selection_key", selection_key(manifest["id"], manifest["vsn"]))
  end

  defp selection_key(id, vsn), do: "#{id}##{vsn}"

  defp parse_selection_key(value) do
    [id, vsn] = String.split(value, "#", parts: 2)
    {vsn, ""} = Integer.parse(vsn)
    {id, vsn}
  end

  defp instantiate_error(:unknown_agent_capability),
    do: invalid(%{"definition_id" => ["Select an available bot definition."]})

  defp instantiate_error({:capability_unavailable, _reference, _reasons}),
    do: invalid(%{"capabilities" => ["One selected capability is not ready."]})

  defp instantiate_error({:capability_not_assignable_to_agent, _reference, _kind}),
    do: invalid(%{"capabilities" => ["One selected capability is not assignable."]})

  defp instantiate_error(:agent_does_not_support_tools),
    do: invalid(%{"capabilities" => ["The bot definition does not support these capabilities."]})

  defp instantiate_error(:agent_capability_has_no_model),
    do: invalid(%{"model" => ["The selected definition does not accept a model."]})

  defp instantiate_error(:agent_capability_has_no_prompt),
    do: invalid(%{"prompt" => ["The selected definition does not accept a prompt."]})

  defp instantiate_error(_reason), do: invalid(%{"base" => ["The bot definition is not valid."]})

  defp command_error({:agent_enabled_but_not_materialized, id, _reason}) do
    %{
      code: :bot_enabled_not_materialized,
      fields: %{"base" => ["The bot was saved, but Runtime is not ready."]},
      agent_id: id
    }
  end

  defp command_error(_reason),
    do: %{code: :bot_create_failed, fields: %{"base" => ["The bot could not be saved."]}}

  defp invalid(fields), do: %{code: :invalid_bot, fields: fields}
end
