defmodule Jidoka.Library do
  @moduledoc """
  Owns the trusted, dynamic capability library for data-defined Actors.

  Stable references select approved Agents, Actions, schemas, flows,
  extensions, and values. The Library is add-only while the application runs,
  so accepted Actor documents keep their meaning.

  Generated JSON can use Library references. Only trusted application code can
  register executable targets.
  """

  use GenServer

  alias Jido.Agent
  alias Jido.Authoring.Registry
  alias Jidoka.Actions.{Add, Multiply}
  alias Jidoka.Agents.{Counter, Greeter, React}

  @default_entries %{
    {"jidoka/agents/counter", 1} => {:agent, Counter},
    {"jidoka/agents/greeter", 1} => {:agent, Greeter},
    {"jidoka/agents/react", 1} => {:agent, React},
    {"actions/greet/v1", 1} => {:action, Jidoka.Actions.Greet},
    {"actions/increment/v1", 1} => {:action, Jidoka.Actions.Increment},
    {"actions/add/v1", 1} => {:action, Add},
    {"actions/multiply/v1", 1} => {:action, Multiply},
    {"actions/reset-counter/v1", 1} => {:action, Jidoka.Actions.ResetCounter},
    {"jidoka/keys/amount", 1} => {:atom, :amount},
    {"jidoka/keys/data", 1} => {:atom, :data},
    {"jido.ai/agent", 1} => {:extension, Jido.AI.Agent.Extension},
    {"jido.ai/reasoning/react", 1} => {:flow, Jido.AI.Reasoning.ReAct},
    {"jidoka/schemas/counter-state", 1} => {:schema, Counter.definition().schema},
    {"jidoka/schemas/greeter-state", 1} => {:schema, Greeter.definition().schema},
    {"jidoka/schemas/react-agent-state", 1} => {:schema, React.definition().schema}
  }

  @type server :: GenServer.server()
  @type entries :: %{optional(Registry.key()) => Registry.entry()}

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    entries = Keyword.get(opts, :entries, @default_entries)

    case Keyword.get(opts, :name, __MODULE__) do
      nil -> GenServer.start_link(__MODULE__, entries)
      name -> GenServer.start_link(__MODULE__, entries, name: name)
    end
  end

  @doc "Returns a snapshot of the trusted Jido Authoring Registry."
  @spec registry(server()) :: Registry.t()
  def registry(server \\ __MODULE__), do: GenServer.call(server, :registry)

  @doc "Returns the current Library revision."
  @spec revision(server()) :: non_neg_integer()
  def revision(server \\ __MODULE__), do: GenServer.call(server, :revision)

  @doc "Returns JSON-safe references that an Agent generator can select."
  @spec references(server()) :: [map()]
  def references(server \\ __MODULE__), do: GenServer.call(server, :references)

  @doc "Adds trusted entries without changing or removing existing references."
  @spec register(entries(), server()) :: :ok | {:error, term()}
  def register(entries, server \\ __MODULE__)

  def register(entries, server) when is_map(entries) and not is_struct(entries),
    do: GenServer.call(server, {:register, entries})

  def register(_entries, _server), do: {:error, :invalid_library_entries}

  @doc false
  @spec default_entries() :: entries()
  def default_entries, do: @default_entries

  @doc "Returns JSON-safe descriptions of the Actions available to Actor authors."
  @spec entries() :: [map()]
  def entries do
    registry().entries
    |> Enum.flat_map(fn
      {{id, vsn}, {:action, module}} -> [describe_entry(id, vsn, module)]
      {_reference, _entry} -> []
    end)
    |> Enum.sort_by(&{&1["id"], &1["vsn"]})
  end

  @doc "Returns the public description for one stable Action ID."
  @spec describe(term()) :: {:ok, map()} | {:error, {:unknown_action, term()}}
  def describe(id) do
    with {:ok, module} <- fetch(id), do: {:ok, describe_entry(id, 1, module)}
  end

  @doc "Resolves a stable Action ID to its trusted module."
  @spec fetch(term()) :: {:ok, module()} | {:error, {:unknown_action, term()}}
  def fetch(id) do
    case Registry.resolve(registry(), {id, 1}, :action) do
      {:ok, action} -> {:ok, action}
      {:error, _reason} -> {:error, {:unknown_action, id}}
    end
  end

  @doc "Returns the state fields that one registered Action reads and writes."
  @spec state_requirements(term()) :: {:ok, map()} | {:error, {:unknown_action, term()}}
  def state_requirements(id) do
    with {:ok, module} <- fetch(id), do: {:ok, module.state_requirements()}
  end

  @doc "Maps supplied JSON default keys to the Action schema's trusted keys."
  @spec normalize_defaults(term(), term()) :: {:ok, map()} | {:error, term()}
  def normalize_defaults(id, defaults) do
    with {:ok, module} <- fetch(id), do: normalize_values(module, defaults, :defaults)
  end

  @doc "Merges defaults and call input, then validates the complete Action input."
  @spec normalize_input(term(), term(), term()) :: {:ok, map()} | {:error, term()}
  def normalize_input(id, input, defaults) do
    with {:ok, module} <- fetch(id),
         {:ok, defaults} <- normalize_values(module, defaults, :defaults),
         {:ok, input} <- normalize_values(module, input, :input) do
      module.validate_params(Map.merge(defaults, input))
    end
  end

  @doc "Runs one registered Action against supplied in-memory state."
  @spec test_run(term(), term(), term()) :: {:ok, map()} | {:error, term()}
  def test_run(id, input, state)
      when is_map(input) and not is_struct(input) and is_map(state) and not is_struct(state) do
    with {:ok, module} <- fetch(id),
         {:ok, normalized_input} <- normalize_input(id, input, %{}),
         {:ok, result} <- Jido.Exec.run(module, normalized_input, %{agent_state: %{data: state}}),
         {:ok, projection} <- test_projection(result, state) do
      {:ok,
       Map.merge(
         %{
           action_id: id,
           state_before: state
         },
         projection
       )}
    end
  rescue
    error -> {:error, {:action_test_failed, Exception.message(error)}}
  end

  def test_run(_id, _input, _state), do: {:error, :invalid_action_test_input}

  @doc "Decodes one trusted Jido Agent definition document."
  @spec decode_agent(map()) :: {:ok, Agent.definition()} | {:error, term()}
  def decode_agent(document) when is_map(document) and not is_struct(document) do
    registry = registry()

    with {:ok, document} <- prepare_codec_document(document),
         {:ok, json} <- Jason.encode(document) do
      Jido.Authoring.decode_json(json, registry: registry, codec: Jido.Agent.Codec)
    end
  end

  def decode_agent(_document), do: {:error, :invalid_agent_definition_document}

  @doc "Encodes one Agent definition as a JSON-safe Authoring document."
  @spec encode_agent(Agent.definition()) :: {:ok, map()} | {:error, term()}
  def encode_agent(%Agent{} = definition) do
    registry = registry()

    with :ok <- portable_definition(definition),
         {:ok, json} <-
           Jido.Authoring.encode_json(definition,
             registry: registry,
             codec: Jido.Agent.Codec
           ),
         {:ok, document} <- Jason.decode(json),
         {:ok, document} <- remove_codec_topology(document) do
      {:ok, document}
    end
  end

  def encode_agent(_definition), do: {:error, :invalid_agent_definition}

  @doc "Returns one JSON-safe public operation for an Agent route."
  @spec operation(map()) :: {:ok, map()} | {:error, term()}
  def operation(%{path: path, handler: %{kind: kind, target: target}, defaults: defaults})
      when is_binary(path) and kind in [:action, :flow] and is_atom(target) do
    with {:ok, reference} <- Registry.encode_reference(registry(), kind, target),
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
      false -> {:error, {:invalid_library_target, target}}
      {:error, _reason} = error -> error
    end
  end

  def operation(_route), do: {:error, :invalid_agent_route}

  @doc "Maps public JSON input keys to the trusted route input keys."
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
      false -> {:error, :invalid_library_target}
      {:error, _reason} = error -> error
      _other -> {:error, :invalid_agent_route}
    end
  end

  def normalize_agent_input(_definition, _signal_type, _input),
    do: {:error, :invalid_agent_input}

  @doc false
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

  @impl true
  def init(entries) do
    case build_registry(entries) do
      {:ok, registry} -> {:ok, %{entries: entries, registry: registry, revision: 0}}
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def handle_call(:registry, _from, state), do: {:reply, state.registry, state}

  def handle_call(:revision, _from, state), do: {:reply, state.revision, state}

  def handle_call(:references, _from, state) do
    references =
      state.entries
      |> Enum.map(fn {{id, vsn}, {kind, _target}} ->
        %{"id" => id, "vsn" => vsn, "kind" => Atom.to_string(kind)}
      end)
      |> Enum.sort_by(&{&1["id"], &1["vsn"], &1["kind"]})

    {:reply, references, state}
  end

  def handle_call({:register, additions}, _from, state) do
    with :ok <- additive(state.entries, additions),
         entries = Map.merge(state.entries, additions),
         {:ok, registry} <- build_registry(entries) do
      if entries == state.entries do
        {:reply, :ok, state}
      else
        {:reply, :ok,
         %{state | entries: entries, registry: registry, revision: state.revision + 1}}
      end
    else
      {:error, reason} -> {:reply, {:error, reason}, state}
    end
  end

  defp additive(current, additions) do
    Enum.reduce_while(additions, :ok, fn {reference, entry}, :ok ->
      case Map.fetch(current, reference) do
        :error -> {:cont, :ok}
        {:ok, ^entry} -> {:cont, :ok}
        {:ok, _other} -> {:halt, {:error, {:library_entry_conflict, reference}}}
      end
    end)
  end

  defp build_registry(entries) do
    with :ok <- load_targets(entries),
         :ok <- validate_targets(entries),
         do: Registry.new(entries)
  end

  defp load_targets(entries) do
    Enum.reduce_while(entries, :ok, fn
      {reference, {kind, target}}, :ok
      when kind in [:action, :agent, :extension, :flow, :plugin] and is_atom(target) ->
        case Code.ensure_loaded(target) do
          {:module, ^target} -> {:cont, :ok}
          {:error, reason} -> {:halt, {:error, {:library_target_unavailable, reference, reason}}}
        end

      {_entry, _target}, :ok ->
        {:cont, :ok}
    end)
  end

  defp validate_targets(entries) do
    Enum.reduce_while(entries, :ok, fn
      {reference, {kind, target}}, :ok ->
        case validate_target(kind, target) do
          :ok -> {:cont, :ok}
          {:error, reason} -> {:halt, {:error, {:invalid_library_target, reference, reason}}}
        end

      {reference, _entry}, :ok ->
        {:halt, {:error, {:invalid_library_target, reference, :invalid_library_entry}}}
    end)
  end

  defp validate_target(:action, target) do
    with :ok <- Jido.Instruction.validate(target),
         :ok <- required_callbacks(target, [:authoring_contract, :state_requirements, :schema]) do
      :ok
    end
  end

  defp validate_target(:flow, target) do
    with :ok <- Jido.Instruction.validate(target),
         do: required_callbacks(target, [:authoring_contract])
  end

  defp validate_target(:agent, target) do
    with :ok <- required_callbacks(target, [:definition]),
         %Agent{} = definition <- target.definition(),
         true <- Agent.definition?(definition),
         {:ok, %Agent{}} <- Agent.validate(definition) do
      :ok
    else
      false -> {:error, :expected_agent_definition}
      other -> {:error, {:invalid_agent_definition, other}}
    end
  rescue
    error -> {:error, {:agent_definition_exception, Exception.message(error)}}
  catch
    kind, reason -> {:error, {:agent_definition_failure, kind, reason}}
  end

  defp validate_target(kind, target) when kind in [:extension, :plugin] do
    case Jido.Agent.Extension.provider(target) do
      {:ok, ^target} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_target(:schema, target) do
    with true <- not is_nil(Zoi.Type.impl_for(target)),
         :ok <- Jido.Authoring.validate_static(target) do
      :ok
    else
      false -> {:error, :expected_zoi_schema}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_target(:atom, target)
       when is_atom(target) and target not in [nil, true, false],
       do: :ok

  defp validate_target(:atom, _target), do: {:error, :expected_atom}
  defp validate_target(kind, _target), do: {:error, {:unsupported_library_kind, kind}}

  defp required_callbacks(module, callbacks) do
    case Enum.find(callbacks, &(not function_exported?(module, &1, 0))) do
      nil -> :ok
      callback -> {:error, {:missing_callback, callback, 0}}
    end
  end

  defp describe_entry(id, vsn, module) do
    module.authoring_contract()
    |> Map.put("id", id)
    |> Map.put("vsn", vsn)
    |> Map.put("state_requirements", module.state_requirements())
  end

  defp normalize_values(module, values, field)
       when is_map(values) and not is_struct(values) do
    mapping = input_keys(module)

    values
    |> Enum.reduce_while({:ok, %{}}, fn {key, value}, {:ok, normalized} ->
      public_key = if is_atom(key), do: Atom.to_string(key), else: key

      case Map.fetch(mapping, public_key) do
        {:ok, trusted_key} ->
          if Map.has_key?(normalized, trusted_key) do
            {:halt, {:error, {:duplicate_action_input, field, public_key}}}
          else
            {:cont, {:ok, Map.put(normalized, trusted_key, value)}}
          end

        :error ->
          {:halt, {:error, {:unknown_action_input, field, public_key}}}
      end
    end)
    |> then(fn
      {:ok, normalized} -> validate_supplied_values(module, normalized, field)
      {:error, _reason} = error -> error
    end)
  end

  defp normalize_values(_module, values, field),
    do: {:error, {:invalid_action_input, field, values}}

  defp validate_supplied_values(_module, values, _field) when map_size(values) == 0,
    do: {:ok, values}

  defp validate_supplied_values(module, values, field) do
    properties = input_fields(module)

    Enum.reduce_while(values, {:ok, values}, fn {key, value}, result ->
      property = Map.fetch!(properties, key)

      case Zoi.parse(property, value) do
        {:ok, _value} -> {:cont, result}
        {:error, reason} -> {:halt, {:error, {:invalid_action_input, field, key, reason}}}
      end
    end)
  rescue
    error -> {:error, {:invalid_action_input, field, Exception.message(error)}}
  end

  defp input_keys(module) do
    module
    |> input_fields()
    |> Map.keys()
    |> Map.new(fn key -> {to_string(key), key} end)
  end

  defp input_fields(module), do: schema_fields(module.schema())

  defp test_projection(%{data: data}, _state_before) when is_map(data),
    do: {:ok, %{state_after: data}}

  defp test_projection(result, state_before),
    do: {:ok, %{state_after: state_before, output: result}}

  defp schema_fields([]), do: %{}
  defp schema_fields(%Zoi.Types.Map{fields: fields}), do: Map.new(fields)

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
        {:ok, trusted_key} ->
          {:cont, {:ok, Map.put(normalized, trusted_key, value)}}

        :error ->
          {:halt, {:error, {:unknown_agent_input, public_key}}}
      end
    end)
  end

  defp normalize_object(_input, _schema), do: {:error, :invalid_agent_input_schema}

  # The current Jido codec still requires an empty topology field. Keep that
  # compatibility detail at this boundary and out of stored Jidoka documents.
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
