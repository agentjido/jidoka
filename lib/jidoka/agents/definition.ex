defmodule Jidoka.Agents.Definition do
  @moduledoc false

  alias Jido.{Agent, Codec}
  alias Jido.Catalog.Discovery
  alias Jido.Codec.Document
  alias Jido.Plugin.Timer, as: TimerPlugin
  alias Jidoka.Agents.Catalog

  @type_name "jidoka.agent"
  @ai_provider %{"id" => "jido.ai/agent", "vsn" => 1}
  @identity ~r/\A[a-z][a-z0-9_-]{0,63}\z/
  @new_fields ~w(id template name description model prompt capabilities plugins schedules)
  @edit_fields ~w(name description model prompt add_capabilities plugins schedules)
  @secret_fields ~w(api_key access_token refresh_token token secret password client_secret private_key signing_key)

  @doc "Builds a blank Agent definition document."
  def new(fields, catalog) do
    with :ok <- only(fields, @new_fields),
         :ok <- check_json(fields, []),
         {:ok, id} <- identity(fields["id"]),
         {:ok, template} <- initial_definition(fields["template"], id, catalog),
         {:ok, _document, _capabilities} = result <-
           from_definition(id, template, fields, catalog) do
      result
    else
      {:error, %{issues: _}} = error -> error
      _ -> invalid(["template"], :invalid_template, "Select an exact Agent template.")
    end
  end

  @doc "Builds a revision from a decoded definition and document."
  def from_definition(id, definition, fields, catalog) do
    with {:ok, encoded} <- Codec.encode(definition, catalog: catalog.registry) do
      document = %{
        "type" => @type_name,
        "version" => 1,
        "id" => id,
        "name" => definition.name,
        "description" => definition.description || "",
        "definition" => encoded
      }

      update(document, fields, "capabilities", catalog)
    end
  end

  defp initial_definition(nil, id, _catalog) do
    Agent.define(%{
      name: id,
      schema: Jido.Joi.object(%{}),
      signal_source: "/jidoka/agents/" <> id
    })
  end

  defp initial_definition(%{"id" => _, "vsn" => _} = ref, _id, catalog) do
    case Catalog.find(catalog, ref) do
      {:ok, %{kind: "agent", target: target}} -> {:ok, Agent.definition(target)}
      _ -> {:error, :invalid_template}
    end
  end

  defp initial_definition(_ref, _id, _catalog), do: {:error, :invalid_template}

  @doc "Applies the requested document edits and validates the result."
  def edit(document, fields, catalog) do
    with :ok <- only(fields, @edit_fields),
         :ok <- check_json(fields, []) do
      update(document, fields, "add_capabilities", catalog)
    end
  end

  @doc "Reads the fields shown by the structured Agent editor."
  def editor_fields(document) do
    fields = Map.take(document, ~w(name description))

    case ai_config(document) do
      config when is_map(config) ->
        fields
        |> Map.merge(Map.take(document, ["schedules"]))
        |> Map.merge(%{
          "model" => config["model"] || "",
          "prompt" => config["instructions"] || ""
        })

      _other ->
        fields
    end
  end

  @doc "Validates and applies the fields available in the structured editor."
  def edit_fields(document, fields, catalog) do
    with :ok <- only(fields, ["schedules" | Map.keys(editor_fields(document))]),
         {:ok, fields} <- editor_model(fields) do
      edit(document, fields, catalog)
    end
  end

  defp editor_model(%{"model" => model} = fields) when is_binary(model) do
    case LLMDB.parse(model) do
      {:ok, reference} -> {:ok, %{fields | "model" => LLMDB.format(reference)}}
      {:error, _reason} -> invalid(["model"], :invalid_model, "Enter a provider-qualified model.")
    end
  end

  defp editor_model(%{"model" => _model}),
    do: invalid(["model"], :invalid_model, "Enter a provider-qualified model.")

  defp editor_model(fields), do: {:ok, fields}

  @doc "Reads the model configuration from a definition."
  def model_config(document) do
    case ai_config(document) do
      %{"model" => model} = config when is_binary(model) -> Map.take(config, ~w(model options))
      _ -> nil
    end
  end

  @doc false
  def ai_config(%{"definition" => %{"definition" => %{"plugins" => plugins}}})
      when is_list(plugins) do
    Enum.find_value(plugins, fn
      %{"provider" => @ai_provider} = plugin -> plugin_config(plugin)
      _ -> nil
    end)
  end

  def ai_config(_), do: nil

  @doc false
  def plugin_config(plugin), do: get_in(plugin, ["data", "config"])

  @doc "Validates a document against the trusted catalog."
  def validate(document, catalog) do
    with :ok <- only(document, ~w(type version id name description definition schedules)),
         :ok <- envelope(document),
         {:ok, _id} <- identity(document["id"]),
         :ok <- text(document["name"], "name", 200, false),
         :ok <- text(document["description"], "description", 500, true),
         :ok <- check_json(document["definition"], ["definition"]),
         :ok <- no_secrets(document["definition"], ["definition"]),
         {:ok, agent} <- decode(document["definition"], catalog),
         :ok <- validate_schedules(Map.get(document, "schedules", []), agent),
         {:ok, encoded} <- Codec.encode(agent, catalog: catalog.registry),
         :ok <- no_secrets(encoded, ["definition"]) do
      {:ok, %{document | "definition" => encoded}, effective(encoded, catalog)}
    else
      {:error, %{issues: _}} = error -> error
      {:error, issues} when is_list(issues) -> codec_issues(issues)
      _ -> invalid(["definition"], :invalid_jido_definition, "The Jido definition is invalid.")
    end
  end

  defp validate_schedules([], _agent), do: :ok

  defp validate_schedules(schedules, agent) when is_list(schedules) do
    with :ok <- check_json(schedules, ["schedules"]),
         {:ok, _route} <- Agent.Route.select(agent, "jido.ai.request"),
         true <- Enum.all?(schedules, &valid_schedule?/1),
         ids = Enum.map(schedules, & &1["id"]),
         true <- Enum.uniq(ids) == ids do
      :ok
    else
      _invalid -> invalid_schedules()
    end
  end

  defp validate_schedules(_schedules, _agent), do: invalid_schedules()

  defp valid_schedule?(%{"id" => id, "cron" => cron, "prompt" => prompt} = schedule)
       when is_binary(cron) and byte_size(cron) in 1..128 do
    with true <- Map.keys(schedule) -- ~w(id cron prompt timezone) == [],
         {:ok, _id} <- identity(id),
         :ok <- text(prompt, "prompt", 4_096, false),
         true <- String.valid?(cron) and not String.contains?(prompt, <<0>>),
         5 <- length(String.split(cron)),
         {:ok, _due} <-
           TimerPlugin.next_occurrence(
             cron,
             Map.get(schedule, "timezone", "Etc/UTC"),
             DateTime.utc_now()
           ) do
      true
    else
      _invalid -> false
    end
  end

  defp valid_schedule?(_schedule), do: false

  defp invalid_schedules do
    invalid(
      ["schedules"],
      :invalid_schedules,
      "Use unique schedule IDs, five-field cron expressions, and prompt text on an Agent with an AI request route."
    )
  end

  @doc "Reads the Agent ID from the document."
  def identity(id) when is_binary(id) do
    if String.valid?(id) and Regex.match?(@identity, id),
      do: {:ok, id},
      else: invalid(["id"], :invalid_agent_id, "Use a valid Agent ID.")
  end

  def identity(_id), do: invalid(["id"], :invalid_agent_id, "Use a valid Agent ID.")

  @doc "Lists the document paths that changed between definitions."
  def change_paths(nil, document), do: change_paths(%{}, document)

  def change_paths(original, document) do
    changes(original, document, [])
  end

  defp changes(value, value, _path), do: []

  defp changes(original, revised, path) when is_map(original) and is_map(revised) do
    (Map.keys(original) ++ Map.keys(revised))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.flat_map(fn key ->
      case {Map.fetch(original, key), Map.fetch(revised, key)} do
        {{:ok, before}, {:ok, after_change}} -> changes(before, after_change, path ++ [key])
        _ -> [path ++ [key]]
      end
    end)
  end

  defp changes(_original, _revised, path), do: [path]

  defp update(document, fields, capability_key, catalog) do
    jido = document["definition"]
    plugins = jido["definition"]["plugins"]

    with {:ok, plugins} <- configured_plugins(plugins, Map.get(fields, "plugins", []), catalog),
         {:ok, tools} <- tool_refs(Map.get(fields, capability_key, []), catalog),
         {:ok, plugins} <- configure_ai(plugins, fields, tools) do
      encoded = put_in(jido, ["definition", "plugins"], plugins)

      document
      |> Map.merge(Map.take(fields, ~w(name description schedules)))
      |> Map.put("definition", encoded)
      |> validate(catalog)
    end
  end

  defp configured_plugins(plugins, inputs, catalog) when is_list(inputs) do
    Enum.reduce_while(inputs, {:ok, plugins, MapSet.new()}, fn input, {:ok, acc, seen} ->
      with %{"ref" => %{"id" => _, "vsn" => _} = ref, "config" => config} <- input,
           true <- map_size(input) == 2,
           {:ok, %{kind: "plugin", target: provider}} <- Catalog.find(catalog, ref),
           id <- provider.id(),
           false <- MapSet.member?(seen, id) do
        value = %{"id" => id, "vsn" => provider.vsn(), "provider" => ref, "data" => config}

        next =
          put_plugin(acc, value)

        {:cont, {:ok, next, MapSet.put(seen, id)}}
      else
        _ ->
          {:halt,
           invalid(["plugins"], :invalid_plugin, "Select each exact Plugin reference once.")}
      end
    end)
    |> case do
      {:ok, result, _seen} -> {:ok, result}
      error -> error
    end
  end

  defp configured_plugins(_plugins, _inputs, _catalog),
    do: invalid(["plugins"], :invalid_plugins, "Use a list of Plugin configurations.")

  defp put_plugin(plugins, %{"id" => id} = value) do
    case Enum.find_index(plugins, &(&1["id"] == id)) do
      nil -> plugins ++ [value]
      index -> List.replace_at(plugins, index, value)
    end
  end

  defp tool_refs(refs, catalog) when is_list(refs) do
    Enum.reduce_while(refs, {:ok, []}, fn ref, {:ok, tools} ->
      with %{"id" => _, "vsn" => _} <- ref,
           {:ok, %{kind: kind} = candidate} when kind in ["action", "flow"] <-
             Catalog.find(catalog, ref) do
        {:cont, {:ok, [Catalog.key(candidate) | tools]}}
      else
        _ ->
          {:halt,
           invalid(["capabilities"], :invalid_tool, "Select an exact Action or Flow reference.")}
      end
    end)
    |> case do
      {:ok, tools} -> {:ok, Enum.reverse(tools)}
      error -> error
    end
  end

  defp tool_refs(_refs, _catalog),
    do: invalid(["capabilities"], :invalid_tools, "Use a list of capability references.")

  defp configure_ai(plugins, fields, tools) do
    options = Map.take(fields, ~w(model prompt options))

    if map_size(options) == 0 and tools == [] do
      {:ok, plugins}
    else
      with index when is_integer(index) <-
             Enum.find_index(plugins, &(&1["provider"] == @ai_provider)),
           %{"config" => config, "tools" => current_tools} = data <-
             Enum.at(plugins, index)["data"],
           true <- is_map(config) and is_list(current_tools),
           :ok <- ai_options(options) do
        config =
          merge_ai_options(config, options)

        data = %{data | "config" => config, "tools" => Enum.uniq(current_tools ++ tools)}
        {:ok, List.update_at(plugins, index, &Map.put(&1, "data", data))}
      else
        {:error, _} = error ->
          error

        _ ->
          invalid(
            ["plugins"],
            :missing_ai_configuration,
            "These choices require a valid AI Plugin configuration."
          )
      end
    end
  end

  defp merge_ai_options(config, options) do
    Enum.reduce(options, config, fn
      {"model", model}, acc -> Map.put(acc, "model", model)
      {"prompt", prompt}, acc -> Map.put(acc, "instructions", prompt)
      {"options", options}, acc -> Map.put(acc, "options", options)
    end)
  end

  defp ai_options(options) do
    options
    |> Map.delete("options")
    |> Enum.reduce_while(:ok, fn {field, value}, :ok ->
      limit = if field == "model", do: 255, else: 8_000

      case text(value, field, limit, false) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  @doc false
  def effective(encoded, catalog) do
    encoded["definition"]
    |> Map.take(["plugins", "routes"])
    |> references()
    |> Enum.uniq()
    |> Enum.flat_map(fn ref ->
      case Catalog.find(catalog, ref) do
        {:ok, %{kind: kind} = entry} when kind in ["action", "flow", "plugin"] ->
          [Catalog.public(entry)]

        _ ->
          []
      end
    end)
  end

  defp references(%{"$type" => "atom", "id" => id, "vsn" => vsn}),
    do: [%{"id" => id, "vsn" => vsn}]

  defp references(%{"id" => id, "vsn" => vsn} = ref)
       when map_size(ref) == 2 and is_binary(id) and is_integer(vsn),
       do: [ref]

  defp references(value) when is_map(value), do: Enum.flat_map(Map.values(value), &references/1)
  defp references(value) when is_list(value), do: Enum.flat_map(value, &references/1)
  defp references(_value), do: []

  @doc "Decodes a stored Agent document against the catalog."
  def decode(document, catalog) do
    with {:ok, decoder} <- Discovery.bundled_codec("jido.agent.definition", 1) do
      Codec.decode(document, catalog: catalog.registry, codec: decoder)
    end
  end

  defp envelope(%{"type" => @type_name, "version" => 1}), do: :ok
  defp envelope(_), do: invalid([], :invalid_document, "Use a version 1 Jidoka Agent document.")

  defp text(value, key, max, empty?) when is_binary(value) do
    if byte_size(value) <= max and String.valid?(value) and (empty? or String.trim(value) != ""),
      do: :ok,
      else: invalid([key], :invalid_text, "Use valid text within the field limit.")
  end

  defp text(_value, key, _max, _empty?),
    do: invalid([key], :invalid_text, "Use a text value for this field.")

  defp only(value, keys) when is_map(value) and not is_struct(value) do
    if Map.keys(value) -- keys == [],
      do: :ok,
      else: invalid([], :unknown_field, "The request contains an unknown field.")
  end

  defp only(_value, _keys), do: invalid([], :invalid_document, "Use a JSON object.")

  defp check_json(document, path) do
    case Document.check_json(document, 256_000) do
      :ok -> :ok
      {:error, _} -> invalid(path, :invalid_json, "Use a JSON document within the size limit.")
    end
  end

  defp no_secrets(%{"$type" => "map", "entries" => entries}, path) when is_list(entries) do
    entries
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {item, index}, :ok ->
      item_path = path ++ ["entries", index]

      result =
        case item do
          %{"key" => key, "value" => value} -> inspect_field(key, value, item_path)
          _ -> :ok
        end

      if result == :ok, do: {:cont, :ok}, else: {:halt, result}
    end)
  end

  defp no_secrets(value, path) when is_map(value) do
    Enum.reduce_while(value, :ok, fn {key, item}, :ok ->
      result = inspect_field(key, item, path ++ [key])
      if result == :ok, do: {:cont, :ok}, else: {:halt, result}
    end)
  end

  defp no_secrets(value, path) when is_list(value) do
    value
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {item, index}, :ok ->
      result = no_secrets(item, path ++ [index])
      if result == :ok, do: {:cont, :ok}, else: {:halt, result}
    end)
  end

  defp no_secrets(_value, _path), do: :ok

  defp inspect_field(%{"$type" => "atom", "id" => id}, value, path) when is_binary(id),
    do: inspect_field(id |> String.split("/") |> List.last(), value, path)

  defp inspect_field(key, value, path) when key in @secret_fields and is_binary(value),
    do: invalid(path, :literal_credential, "Use a credential reference.")

  defp inspect_field(_key, value, path), do: no_secrets(value, path)

  defp codec_issues(issues) do
    public =
      Enum.map(issues, fn issue ->
        %{
          path: ["definition" | issue.path],
          code: issue.code,
          message: "Jido rejected this value."
        }
      end)

    {:error, %{code: :invalid_agent_definition, issues: public}}
  end

  defp invalid(path, code, message),
    do:
      {:error,
       %{code: :invalid_agent_definition, issues: [%{path: path, code: code, message: message}]}}
end
