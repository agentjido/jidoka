defmodule JidokaTest.AgentDocuments do
  @moduledoc false

  alias Jidoka.Capabilities.Agents.{Counter, Greeter}
  alias Jido.Agent
  alias Jido.Plugin.Scheduler
  alias JidokaTest.Actions.ArmSchedule

  def greeter(id, display_name, initial_state \\ %{}) do
    data =
      Map.merge(
        %{
          "label" => display_name,
          "greetings" => 0,
          "last_message" => nil,
          "last_response" => nil
        },
        initial_state
      )

    state = %{
      data: data
    }

    document(id, display_name, "A data-defined Jidoka greeting Agent", Greeter, state)
  end

  def counter(id, display_name, initial_state \\ %{}) do
    data =
      Map.merge(
        %{"label" => display_name, "count" => 0, "last_change" => 0},
        initial_state
      )

    document(id, display_name, "A test counter Agent", Counter, %{data: data})
  end

  def scheduler_counter(id, display_name, initial_state \\ %{}) do
    data =
      Map.merge(
        %{"label" => display_name, "count" => 0, "last_change" => 0},
        initial_state
      )

    base = Counter.definition()
    {:ok, plugin_data} = Scheduler.lower(%{}, %{})

    contribution = %{
      id: Scheduler.id(),
      provider: Scheduler,
      vsn: Scheduler.vsn(),
      data: plugin_data
    }

    route = %{
      path: "scheduler.arm",
      handler: %{kind: :action, target: ArmSchedule},
      defaults: %{}
    }

    {:ok, definition} =
      Agent.define(%{
        Map.from_struct(base)
        | plugins: base.plugins ++ [contribution],
          routes: base.routes ++ [route]
      })

    definition = %{definition | initial_state: %{data: data}}
    {:ok, instance} = Agent.instantiate(definition, id: id)
    document(id, display_name, "A durable scheduled counter Agent", definition, instance.state)
  end

  defp document(id, display_name, description, module, state) when is_atom(module) do
    definition = %{module.definition() | initial_state: state}
    document(id, display_name, description, definition, state)
  end

  defp document(id, display_name, description, %Agent{} = definition, state) do
    {:ok, authored} = Jidoka.Capabilities.encode_agent(definition)
    {:ok, initial_state} = json_safe(state)

    %{
      "type" => "jidoka.agent",
      "version" => 1,
      "id" => id,
      "name" => display_name,
      "description" => description,
      "initial_state" => initial_state,
      "definition" => authored
    }
  end

  defp json_safe(value) do
    with {:ok, json} <- Jason.encode(value), do: Jason.decode(json)
  end
end
