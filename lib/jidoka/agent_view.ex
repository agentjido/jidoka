defmodule Jidoka.AgentView do
  @moduledoc """
  A surface-neutral public projection of one Jidoka topology member.

  An Agent view is plain data. It does not own a process, execute Agent work,
  or persist state. Data-defined and compiled Agents use the same view shape.
  """

  alias Jido.Agent
  alias Jido.Agent.Authoring
  alias Jido.Codec.Registry
  alias Jidoka.{Capabilities, CodecRegistry}

  @core_agent_id "agents/core/v1"
  @greeter_schema_id "schemas/greeter/v1"
  @assistant_schema_id "schemas/assistant/v1"
  @greet_action_id "actions/greet/v1"
  @assistant_profile_id "ai-profiles/assistant/v1"
  @fast_model_id "models/fast/v1"

  @enforce_keys [
    :id,
    :name,
    :description,
    :source,
    :status,
    :agent_type_id,
    :schema_id,
    :initial_state,
    :state,
    :metadata,
    :operations,
    :error
  ]
  defstruct @enforce_keys

  @type source :: :data_defined | :compiled
  @type status :: :dormant | :running | :unavailable | :error

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t(),
          description: String.t(),
          source: source(),
          status: status(),
          agent_type_id: String.t() | nil,
          schema_id: String.t() | nil,
          initial_state: map(),
          state: map() | nil,
          metadata: map(),
          operations: [map()],
          error: map() | nil
        }

  @doc "Projects one topology member without contacting its Agent process."
  @spec project(map(), keyword()) :: {:ok, t()} | {:error, term()}
  def project(entry, opts \\ [])

  def project(%{key: key, definition: %Agent{} = definition} = entry, opts)
      when is_list(opts) do
    project_definition(entry, key, definition, :data_defined, opts)
  end

  def project(%{key: key, module: module} = entry, opts)
      when is_atom(module) and is_list(opts) do
    if function_exported?(module, :definition, 0) do
      project_definition(entry, key, module.definition(), :compiled, opts)
    else
      Authoring.error("Compiled Agent view requires an Agent definition module")
    end
  end

  def project(_entry, _opts), do: Authoring.error("Agent view requires a topology member")

  defp project_definition(entry, key, definition, source, opts) do
    capability_data = capability_data(definition)
    schema_id = schema_id(definition, capability_data)

    with {:ok, initial_state} <- public_state(entry.initial_state, schema_id),
         {:ok, operations} <- operations(definition, capability_data, source) do
      error = member_error(Keyword.get(opts, :topology_status), key)
      running? = Keyword.get(opts, :running?, false)

      {:ok,
       %__MODULE__{
         id: to_string(key),
         name: public_name(definition, capability_data, key),
         description: definition.description,
         source: source,
         status: status(running?, error),
         agent_type_id: agent_type_id(definition, capability_data),
         schema_id: schema_id,
         initial_state: initial_state,
         state: nil,
         metadata: public_metadata(definition.metadata, source),
         operations: operations,
         error: error
       }}
    end
  end

  @doc "Applies one committed Agent result to an existing view."
  @spec apply_agent(t(), Agent.instance()) :: {:ok, t()} | {:error, term()}
  def apply_agent(%__MODULE__{} = view, %Agent{state: state}) do
    with {:ok, state} <- public_state(state, view.schema_id) do
      {:ok, %{view | state: state, status: :running, error: nil}}
    end
  end

  @doc "Returns a JSON-compatible public map."
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = view) do
    %{
      "id" => view.id,
      "name" => view.name,
      "description" => view.description,
      "source" => Atom.to_string(view.source),
      "status" => Atom.to_string(view.status),
      "agent_type_id" => view.agent_type_id,
      "schema_id" => view.schema_id,
      "initial_state" => view.initial_state,
      "state" => view.state,
      "metadata" => view.metadata,
      "operations" => view.operations,
      "error" => view.error
    }
  end

  @doc "Returns public descriptions of the available Agent capabilities."
  @spec capabilities() :: map()
  def capabilities do
    %{
      "agent_types" => public_capabilities(:agent, [:id, :name, :description]),
      "schemas" => public_capabilities(:schema, [:id, :name, :description, :fields]),
      "actions" => public_capabilities(:action, [:id, :name, :description, :input, :schemas]),
      "ai_profiles" => public_capabilities(:ai_profile, [:id, :name, :description]),
      "models" => public_capabilities(:model, [:id, :name, :description])
    }
  end

  @doc false
  def greeter_request(id, display_name) do
    %{
      "id" => id,
      "agent_type_id" => @core_agent_id,
      "name" => display_name,
      "description" => "A data-defined Jidoka greeting Agent",
      "schema_id" => @greeter_schema_id,
      "initial_state" => %{"label" => display_name},
      "metadata" => %{"kind" => "greeter", "display_name" => display_name},
      "routes" => [
        %{"signal_type" => "agent.greet", "action_id" => @greet_action_id, "defaults" => %{}}
      ]
    }
  end

  @doc false
  def assistant_request(id, display_name) do
    %{
      "id" => id,
      "agent_type_id" => @core_agent_id,
      "name" => display_name,
      "description" => "A data-defined Jidoka AI Agent",
      "schema_id" => @assistant_schema_id,
      "initial_state" => %{},
      "metadata" => %{"kind" => "assistant", "display_name" => display_name},
      "ai_profiles" => [
        %{
          "profile_id" => @assistant_profile_id,
          "model_id" => @fast_model_id,
          "instructions" => "Answer clearly in one short sentence.",
          "controls" => %{
            "timeout" => 120_000,
            "max_iterations" => 2,
            "max_model_calls" => 2
          },
          "result_field" => "answer"
        }
      ],
      "routes" => [
        %{
          "signal_type" => "agent.ask",
          "ai_profile_id" => @assistant_profile_id
        }
      ]
    }
  end

  defp agent_type_id(_definition, %{"agent_type_id" => id}) when is_binary(id), do: id

  defp agent_type_id(definition, _capability_data) do
    identifier(:agent, definition.module)
  end

  defp public_capabilities(kind, fields) do
    kind
    |> Capabilities.entries()
    |> Enum.reject(&(Map.get(&1, :exposure, :public) == :private))
    |> Enum.map(&Map.take(&1, fields))
    |> stringify_maps()
  end

  defp schema_id(_definition, %{"schema_id" => id}) when is_binary(id), do: id
  defp schema_id(definition, _capability_data), do: identifier(:schema, definition.schema)

  defp identifier(kind, value) do
    case Registry.identifier(CodecRegistry.registry(), kind, value) do
      {:ok, id} -> id
      {:error, _reason} -> nil
    end
  end

  defp public_name(definition, _capability_data, key) do
    definition.metadata["display_name"] || definition.name || to_string(key)
  end

  defp capability_data(definition) do
    case definition.metadata["jidoka.capabilities"] do
      data when is_map(data) and not is_struct(data) -> data
      _data -> %{}
    end
  end

  defp public_metadata(metadata, :data_defined) do
    metadata
    |> Map.delete("jidoka.capabilities")
    |> Map.delete("display_name")
  end

  defp public_metadata(_metadata, :compiled), do: %{}

  defp operations(_definition, %{"routes" => routes} = capabilities, :data_defined)
       when is_list(routes) do
    Authoring.traverse(routes, &operation(&1, capabilities))
  end

  defp operations(definition, _capability_data, :compiled) do
    definition.routes
    |> Enum.reduce([], fn route, operations ->
      {target, defaults} = Authoring.split_target(route.target)

      case Capabilities.action_id(target) do
        {:ok, action_id} ->
          case compiled_operation(action_id, route.path, defaults || %{}, route.priority) do
            {:ok, operation} -> [operation | operations]
            {:error, _reason} -> operations
          end

        {:error, _reason} ->
          operations
      end
    end)
    |> Enum.reverse()
    |> then(&{:ok, &1})
  end

  defp operation(
         %{"kind" => "action", "action_id" => action_id, "signal_type" => signal_type} = route,
         _capabilities
       ) do
    with {:ok, action} <- Capabilities.fetch(:action, action_id) do
      {:ok, operation_map(action_id, signal_type, route["defaults"] || %{}, route, action)}
    end
  end

  defp operation(
         %{"kind" => "ai", "ai_profile_id" => profile_id, "signal_type" => signal_type},
         capabilities
       ) do
    profiles = capabilities["ai_profiles"] || []

    with {:ok, profile} <- Capabilities.fetch(:ai_profile, profile_id),
         %{} = document <- Enum.find(profiles, &(&1["profile_id"] == profile_id)),
         {:ok, model} <- Capabilities.fetch(:model, document["model_id"]) do
      {:ok,
       %{
         "kind" => "ai",
         "signal_type" => signal_type,
         "ai_profile_id" => profile_id,
         "model_id" => model.id,
         "name" => profile.name,
         "description" => profile.description,
         "input" => %{"query" => "string"}
       }}
    else
      nil -> Authoring.error("AI Agent operation has no matching profile")
      {:error, _reason} = error -> error
    end
  end

  defp operation(_route, _capabilities), do: Authoring.error("Agent operation is invalid")

  defp compiled_operation(action_id, signal_type, defaults, priority) do
    with {:ok, action} <- Capabilities.fetch(:action, action_id) do
      defaults = public_values(defaults, action.input_keys)
      {:ok, operation_map(action_id, signal_type, defaults, %{"priority" => priority}, action)}
    end
  end

  defp operation_map(action_id, signal_type, defaults, route, action) do
    %{
      "kind" => "action",
      "signal_type" => signal_type,
      "action_id" => action_id,
      "name" => action.name,
      "description" => action.description,
      "input" => action.input,
      "defaults" => defaults,
      "priority" => route["priority"] || 0
    }
  end

  defp public_values(values, mapping) do
    reverse = Map.new(mapping, fn {public, trusted} -> {trusted, public} end)

    Enum.reduce(values, %{}, fn {key, value}, public ->
      public_key = if is_atom(key), do: Map.get(reverse, key), else: key
      if public_key, do: Map.put(public, public_key, value), else: public
    end)
  end

  defp public_state(_state, nil), do: {:ok, %{}}

  defp public_state(state, schema_id) when is_map(state) and not is_struct(state) do
    with {:ok, schema} <- Capabilities.fetch(:schema, schema_id) do
      reverse = Map.new(schema.state_keys, fn {public, trusted} -> {trusted, public} end)

      public =
        Enum.reduce(state, %{}, fn {key, value}, public ->
          public_key =
            cond do
              is_atom(key) -> Map.get(reverse, key)
              is_binary(key) and Map.has_key?(schema.state_keys, key) -> key
              true -> nil
            end

          if public_key, do: Map.put(public, public_key, value), else: public
        end)

      {:ok, public}
    end
  end

  defp public_state(_state, _schema_id), do: Authoring.error("Agent state is invalid")

  defp status(_running?, error) when not is_nil(error), do: :unavailable
  defp status(true, nil), do: :running
  defp status(false, nil), do: :dormant

  defp member_error(nil, _key), do: nil

  defp member_error(%{restore_error: reason}, _key) when not is_nil(reason),
    do: public_error(reason)

  defp member_error(%{errors: errors}, key) when is_map(errors) do
    if Map.has_key?(errors, key), do: %{"code" => "member_unavailable"}
  end

  defp member_error(_status, _key), do: nil

  defp public_error(reason), do: %{"code" => error_code(reason)}

  defp stringify_maps(value) when is_list(value), do: Enum.map(value, &stringify_maps/1)

  defp stringify_maps(value) when is_map(value) do
    Map.new(value, fn {key, item} -> {to_string(key), stringify_maps(item)} end)
  end

  defp stringify_maps(value) when is_atom(value), do: Atom.to_string(value)
  defp stringify_maps(value), do: value

  defp error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code({code, _details}) when is_atom(code), do: Atom.to_string(code)

  defp error_code(%{__struct__: module} = error) do
    if function_exported?(module, :exception, 1) do
      error
      |> Jido.Error.code()
      |> to_string()
    else
      "unavailable"
    end
  end

  defp error_code(_reason), do: "unavailable"
end
