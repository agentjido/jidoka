defmodule Jidoka.Agents.Catalog do
  @moduledoc false

  alias Jido.Catalog, as: Registry
  alias Jido.Connect.Provider
  alias Jidoka.Agents.Builder
  alias Jidoka.Agents.Declarations
  alias Jidoka.Agents.Operator

  @settings Application.compile_env(:jidoka, Jidoka.Agents, [])
  @kinds ~w(action agent atom flow model plugin profile schema skill)

  @providers [
    {Jido.AI.Agent.Plugin, "AI reasoning", "Adds model selection, prompts, and tools."},
    {Jido.Browser.Plugin, "Browser", "Adds browser sessions."},
    {Jido.Chat.Plugin, "Chat", "Adds chat connections, room scope, and commands."},
    {Jido.Memory.Plugin, "Memory", "Adds Agent memory."},
    {Jido.Plugin.Timer, "Timer", "Declares timer settings."},
    {Jido.Realm.Plugin, "Realm", "Adds a workspace for Agent Actions."}
  ]

  @portable_keys ~w(adapter authorization_options authorizer bindings client collections commands
                    config connections credentials data default files headless id identity_options
                    identity_provider interval name options profile realms request response rooms
                    signal_data signal_type source state timeout transport)a

  @doc "Builds the trusted catalog from the configured sources."
  def open(extra_entries \\ Declarations.entries()) do
    entries =
      Enum.map(@providers, &plugin_entry/1) ++
        [
          entry("flow", "jido.ai/reasoning/react", Jido.AI.Reasoning.ReAct),
          entry(
            "flow",
            "jidoka/agents/operator/reasoning",
            Operator.Reasoning,
            "Operator reasoning"
          ),
          entry(
            "action",
            "jidoka/agents/operator/remember",
            Operator.Remember,
            "Remember a Chat note"
          ),
          entry("action", "jidoka/agents/operator/recall", Operator.Recall, "Recall a Chat note"),
          entry(
            "action",
            "jidoka/agents/operator/inspect-system",
            Operator.InspectSystem,
            "Inspect Jidoka inventory"
          ),
          entry(
            "action",
            "jidoka/agents/operator/run-inventory-lua",
            Operator.RunLua,
            "Run Lua as a JidokaLink client"
          ),
          entry("action", "jidoka/actions/run-lua", Jidoka.Agents.Actions.RunLua),
          entry("schema", "jidoka/schemas/empty-state", Jido.Joi.object(%{})),
          entry("atom", "jido.chat/commands/send-message", Jido.Chat.SendMessage),
          entry(
            "action",
            "jidoka/chat/read-history",
            Jidoka.Agents.Actions.ReadChatHistory,
            "Read Chat history",
            "Reads bounded Chat history for the current Agent."
          ),
          entry(
            "action",
            "jidoka/chat/post-message",
            Jidoka.Agents.Actions.PostChatMessage,
            "Post to Chat",
            "Posts under the current Agent's Chat identity."
          )
        ] ++
        atom_entries() ++
        connect_entries() ++
        Keyword.get(@settings, :entries, [])

    manifest =
      ([
         Operator.catalog_entry(),
         %{id: Operator.Memory.id(), vsn: 1, target: Operator.Memory},
         %{id: Operator.Workspace.id(), vsn: 1, target: Operator.Workspace},
         %{id: Builder.Workspace.id(), vsn: 1, target: Builder.Workspace}
       ] ++
         Enum.map(
           Builder.Tools.all(),
           &%{id: "jidoka/agents/builder/" <> &1.name(), vsn: 1, target: &1}
         ) ++
         Enum.map(entries, &Map.take(&1, [:id, :vsn, :target])))
      |> then(&Registry.Manifest.new!(__MODULE__, :jidoka, &1))

    builtin = Map.new(manifest.entries, &{{&1.id, &1.vsn}, &1.target})
    builtin_targets = MapSet.new(Map.values(builtin))

    extras =
      Enum.reject(extra_entries, fn entry ->
        case Map.fetch(builtin, {entry.id, entry.vsn}) do
          {:ok, target} -> target == entry.target
          :error -> not is_atom(entry.target) and MapSet.member?(builtin_targets, entry.target)
        end
      end)

    registry = Registry.new!([manifest | extras])
    %{registry: registry, entries: Enum.sort_by(entries, &{&1.id, &1.vsn})}
  end

  @doc "Finds a catalog entry by reference."
  def find(catalog, ref)

  def find(%{entries: entries}, id) when is_binary(id) do
    entries |> Enum.filter(&(&1.id == id)) |> List.last() |> found()
  end

  def find(%{entries: entries}, {id, vsn}) when is_binary(id) and is_integer(vsn) and vsn > 0 do
    entries |> Enum.find(&(&1.id == id and &1.vsn == vsn)) |> found()
  end

  def find(catalog, %{"id" => id, "vsn" => vsn} = ref) when map_size(ref) == 2,
    do: find(catalog, {id, vsn})

  def find(catalog, %{id: id, vsn: vsn} = ref) when map_size(ref) == 2,
    do: find(catalog, {id, vsn})

  def find(_catalog, _ref), do: {:error, :unknown_capability}

  @doc "Lists entries in the catalog."
  def list(%{entries: entries}), do: Enum.map(entries, &public/1)

  @doc "Builds the catalog representation used by Agent authors."
  def public(entry) do
    %{
      "id" => entry.id,
      "vsn" => entry.vsn,
      "key" => key(entry),
      "kind" => entry.kind,
      "label" => entry.label,
      "description" => entry.description,
      "tags" => Map.get(entry, :tags, []),
      "assignable_to_agent" => entry.kind in ~w(action flow plugin),
      "readiness" => readiness(entry),
      "input_schema" => schema(entry, :schema),
      "output_schema" => schema(entry, :output_schema),
      "workbench_testable" => Map.get(entry, :workbench_testable, false)
    }
  end

  @doc "Gets the ID and version of a catalog entry."
  def key(entry), do: %{"id" => entry.id, "vsn" => entry.vsn}

  @doc "Checks the dependencies of a catalog entry."
  def readiness(entry) do
    ready =
      entry.kind not in ~w(action agent flow plugin) or Code.ensure_loaded?(entry.target)

    %{
      "available" => ready,
      "status" => if(ready, do: "ready", else: "unavailable"),
      "reasons" => if(ready, do: [], else: ["required_module_unavailable"])
    }
  end

  @doc "Searches the catalog with the given filters."
  def search(params, models) when is_map(params) and not is_struct(params) do
    if Enum.all?(params, &valid_option?/1) do
      query = params |> Map.get("query", "") |> String.downcase() |> String.split()
      limit = Map.get(params, "limit", 20)
      offset = Map.get(params, "offset", 0)
      filters = Map.take(params, ~w(kind available assignable_to_agent))

      matches =
        params
        |> search_entries(models)
        |> Enum.filter(&matches?(&1, filters, query))
        |> Enum.sort_by(&{&1["id"], Map.get(&1, "vsn", 0), &1["kind"]})

      total = length(matches)
      next_offset = offset + limit

      {:ok,
       %{
         items: Enum.slice(matches, offset, limit),
         limit: limit,
         offset: offset,
         total: total,
         next_offset: if(next_offset < total, do: next_offset)
       }}
    else
      {:error, :invalid_agent_authoring_options}
    end
  end

  def search(_params, _models), do: {:error, :invalid_agent_authoring_options}

  @doc "Runs a trusted Action with test input and state."
  def test_action(catalog, reference, input, state)
      when is_map(input) and not is_struct(input) and is_map(state) and not is_struct(state) do
    with {:ok, %{kind: "action", target: action} = entry} <- find(catalog, reference),
         true <- Map.get(entry, :workbench_testable, false),
         params = action_input(input, Jido.Joi.to_json_schema(action.schema())),
         :ok <- distinct_input_keys(input, params),
         {:ok, output} <-
           Jido.Exec.run(action, params, %{agent_state: %{data: state}}, deadline_ms: 1_000),
         {:ok, json} <- Jason.encode(output),
         {:ok, output} <- Jason.decode(json) do
      {:ok, %{"output" => output}}
    else
      {:error, :unknown_capability} = error -> error
      false -> {:error, :action_not_testable}
      {:ok, %{kind: _}} -> {:error, :action_not_testable}
      _ -> {:error, :invalid_action_test}
    end
  end

  def test_action(_catalog, _reference, _input, _state), do: {:error, :invalid_action_test}

  defp action_input(input, %{properties: properties}) when is_map(input) and is_map(properties) do
    fields = Map.new(properties, fn {key, schema} -> {to_string(key), {key, schema}} end)

    Map.new(input, fn {key, value} ->
      case Map.fetch(fields, key) do
        {:ok, {field, schema}} -> {field, action_input(value, schema)}
        :error -> {key, value}
      end
    end)
  end

  defp action_input(input, %{items: schema}) when is_list(input),
    do: Enum.map(input, &action_input(&1, schema))

  defp action_input(input, _schema), do: input

  defp distinct_input_keys(input, params) when map_size(input) == map_size(params), do: :ok
  defp distinct_input_keys(_input, _params), do: {:error, :invalid_action_test}

  defp valid_option?({"query", value}), do: is_binary(value) and String.valid?(value)
  defp valid_option?({"kind", value}), do: value in @kinds

  defp valid_option?({key, value}) when key in ~w(available assignable_to_agent),
    do: is_boolean(value)

  defp valid_option?({"limit", value}), do: is_integer(value) and value in 1..100
  defp valid_option?({"offset", value}), do: is_integer(value) and value >= 0
  defp valid_option?(_), do: false

  defp search_entries(%{"kind" => "model"}, models), do: Enum.map(models, &model_entry/1)

  defp search_entries(_params, models) do
    catalog = open()

    Enum.map(catalog.entries, &summary/1) ++ Enum.map(models, &model_entry/1)
  end

  defp summary(entry) do
    %{
      "id" => entry.id,
      "vsn" => entry.vsn,
      "key" => key(entry),
      "kind" => entry.kind,
      "label" => entry.label,
      "description" => entry.description,
      "tags" => Map.get(entry, :tags, []),
      "assignable_to_agent" => entry.kind in ~w(action flow plugin),
      "readiness" => readiness(entry)
    }
  end

  defp model_entry(id) do
    %{
      "id" => id,
      "kind" => "model",
      "label" => id,
      "assignable_to_agent" => false,
      "readiness" => %{"available" => true, "status" => "ready", "reasons" => []}
    }
  end

  defp matches?(entry, filters, query) do
    text =
      [entry["id"], entry["label"], entry["description"] | Map.get(entry, "tags", [])]
      |> Enum.join(" ")
      |> String.downcase()

    Enum.all?(filters, fn
      {"available", value} -> entry["readiness"]["available"] == value
      {key, value} -> entry[key] == value
    end) and Enum.all?(query, &String.contains?(text, &1))
  end

  defp schema(%{kind: "action", target: action}, function) do
    if Code.ensure_loaded?(action) and function_exported?(action, function, 0) do
      action |> apply(function, []) |> Jido.Joi.to_json_schema() |> json_keys()
    end
  end

  defp schema(%{kind: "schema", target: schema}, :schema),
    do: schema |> Jido.Joi.to_json_schema() |> json_keys()

  defp schema(_entry, _function), do: nil

  defp json_keys(schema), do: schema |> Jason.encode!() |> Jason.decode!()

  defp plugin_entry({module, label, description}) do
    entry("plugin", module.id(), module, label, description, module.vsn())
  end

  defp entry(kind, id, target, label \\ nil, description \\ nil, vsn \\ 1),
    do: %{
      kind: kind,
      id: id,
      vsn: vsn,
      target: target,
      label: label || id,
      description: description
    }

  defp atom_entries do
    for atom <- @portable_keys do
      entry("atom", "jidoka/keys/" <> Atom.to_string(atom), atom)
    end
  end

  defp connect_entries do
    for {id, provider} <- Keyword.get(@settings, :connect, []),
        {:ok, %{actions: actions}} = Provider.generated_modules(provider),
        action <- actions do
      entry(
        "action",
        "connect/#{id}/#{action.operation_id()}",
        action,
        action.name(),
        action.description()
      )
    end
  end

  defp found(nil), do: {:error, :unknown_capability}
  defp found(entry), do: {:ok, entry}
end
