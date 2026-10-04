defmodule Jidoka.Capabilities do
  @moduledoc """
  The trusted capability library for data-defined Jidoka Agents.

  Stored definitions select these capabilities by stable string ID. They
  cannot add modules, schemas, Actions, atoms, or aliases to this library.
  """

  @behaviour Jido.Codec.Registry.Provider

  alias Jido.Codec.Registry

  @core_agent_id "agents/core/v1"
  @greeter_schema_id "schemas/greeter/v1"
  @counter_schema_id "schemas/counter/v1"
  @topology_schema_id "schemas/jidoka-topology/v1"
  @greet_action_id "actions/greet/v1"
  @increment_action_id "actions/increment/v1"
  @reset_action_id "actions/reset-counter/v1"

  @doc "Returns the private stable Registry used by the Jido instance."
  @impl true
  def registry do
    Registry.new!(registry_entries())
  end

  @doc "Returns safe public capability descriptions."
  @spec public() :: map()
  def public do
    %{
      "agent_types" =>
        public_entries(:agent)
        |> Enum.map(&Map.take(&1, [:id, :name, :description]))
        |> stringify_maps(),
      "schemas" =>
        public_entries(:schema)
        |> Enum.map(&Map.take(&1, [:id, :name, :description, :fields]))
        |> stringify_maps(),
      "actions" =>
        public_entries(:action)
        |> Enum.map(&Map.take(&1, [:id, :name, :description, :input, :schemas]))
        |> stringify_maps()
    }
  end

  @doc false
  def fetch(kind, id) when kind in [:agent, :schema, :action] and is_binary(id) do
    case Enum.find(manifest(), &(&1.kind == kind and &1.id == id)) do
      nil -> {:error, {:unknown_capability, kind, id}}
      capability -> {:ok, capability}
    end
  end

  def fetch(kind, id), do: {:error, {:unknown_capability, kind, id}}

  @doc false
  def normalize_action_input(action_id, input, defaults \\ %{}) do
    with {:ok, action} <- fetch(:action, action_id),
         {:ok, input} <- normalize_known_values(input, action.input_keys, :input),
         {:ok, defaults} <- normalize_known_values(defaults, action.input_keys, :defaults),
         do: action.value.validate_params(Map.merge(defaults, input))
  end

  @doc false
  def action_id(module) when is_atom(module) do
    case Enum.find(manifest(), &(&1.kind == :action and &1.value == module)) do
      nil -> {:error, :unknown_action}
      capability -> {:ok, capability.id}
    end
  end

  @doc false
  def core_agent_id, do: @core_agent_id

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

  defp registry_entries do
    capabilities =
      Map.new(manifest(), fn capability ->
        {capability.id, {capability.kind, capability.value}}
      end)

    atoms =
      [
        :amount,
        :count,
        :greetings,
        :id,
        :key,
        :label,
        :last_change,
        :last_message,
        :last_response,
        :message
      ]
      |> Map.new(fn atom -> {"atoms/#{Atom.to_string(atom)}/v1", {:atom, atom}} end)

    capabilities
    |> Map.merge(atoms)
    |> Map.put("agents/jidoka-assistant/v1", {:agent, Jidoka.Agents.Assistant})
  end

  defp manifest do
    [
      %{
        id: @core_agent_id,
        kind: :agent,
        name: "Core Agent",
        description: "A neutral Jido Agent definition.",
        value: Jido.Agent
      },
      %{
        id: @topology_schema_id,
        kind: :schema,
        name: "Jidoka topology",
        description: "The input schema for the root Jidoka topology.",
        fields: %{},
        state_keys: %{},
        value: Jidoka.Topology.topology().schema
      },
      %{
        id: @greeter_schema_id,
        kind: :schema,
        name: "Greeter",
        description: "Greeting count and the last greeting exchange.",
        fields: %{
          "label" => "string",
          "greetings" => "integer",
          "last_message" => "string|null",
          "last_response" => "string|null"
        },
        state_keys: %{
          "label" => :label,
          "greetings" => :greetings,
          "last_message" => :last_message,
          "last_response" => :last_response
        },
        value:
          Zoi.object(%{
            label: Zoi.string() |> Zoi.default("Agent"),
            greetings: Zoi.integer() |> Zoi.default(0),
            last_message: Zoi.string() |> Zoi.nullable() |> Zoi.default(nil),
            last_response: Zoi.string() |> Zoi.nullable() |> Zoi.default(nil)
          })
      },
      %{
        id: @counter_schema_id,
        kind: :schema,
        name: "Counter",
        description: "A counter with its last applied change.",
        fields: %{
          "label" => "string",
          "count" => "integer",
          "last_change" => "integer"
        },
        state_keys: %{
          "label" => :label,
          "count" => :count,
          "last_change" => :last_change
        },
        value:
          Zoi.object(%{
            label: Zoi.string() |> Zoi.default("Counter"),
            count: Zoi.integer() |> Zoi.default(0),
            last_change: Zoi.integer() |> Zoi.default(0)
          })
      },
      %{
        id: @greet_action_id,
        kind: :action,
        name: "Greet",
        description: "Record one greeting and prepare a reply.",
        input: %{"message" => "string"},
        input_keys: %{"message" => :message},
        schemas: [@greeter_schema_id],
        value: Jidoka.Actions.Greet
      },
      %{
        id: @increment_action_id,
        kind: :action,
        name: "Increment",
        description: "Add an integer amount to a counter.",
        input: %{"amount" => "integer"},
        input_keys: %{"amount" => :amount},
        schemas: [@counter_schema_id],
        value: Jidoka.Actions.Increment
      },
      %{
        id: @reset_action_id,
        kind: :action,
        name: "Reset counter",
        description: "Reset a counter to zero.",
        input: %{},
        input_keys: %{},
        schemas: [@counter_schema_id],
        value: Jidoka.Actions.ResetCounter
      }
    ]
  end

  defp public_entries(kind),
    do: Enum.filter(manifest(), &(&1.kind == kind and &1.id != @topology_schema_id))

  defp normalize_known_values(value, mapping, field)
       when is_map(value) and not is_struct(value) do
    Enum.reduce_while(value, {:ok, %{}}, fn {key, item}, {:ok, acc} ->
      public_key = if is_atom(key), do: Atom.to_string(key), else: key

      case Map.fetch(mapping, public_key) do
        {:ok, trusted_key} -> {:cont, {:ok, Map.put(acc, trusted_key, item)}}
        :error -> {:halt, invalid("Unknown #{field} field", %{field: public_key})}
      end
    end)
  end

  defp normalize_known_values(_value, _mapping, field),
    do: invalid("#{field} must be an object")

  defp invalid(message, details \\ %{}) do
    {:error,
     Jido.Error.validation_error(message,
       kind: :input,
       subject: __MODULE__,
       details: details
     )}
  end

  defp stringify_maps(value) when is_list(value), do: Enum.map(value, &stringify_maps/1)

  defp stringify_maps(value) when is_map(value) do
    Map.new(value, fn {key, item} -> {to_string(key), stringify_maps(item)} end)
  end

  defp stringify_maps(value) when is_atom(value), do: Atom.to_string(value)
  defp stringify_maps(value), do: value
end
