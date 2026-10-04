defmodule Jidoka.AgentViewTest do
  use Jidoka.DataCase, async: true

  alias Jidoka.{AgentDefinition, AgentView, Capabilities}

  test "projects a data-defined Agent without a compiled view module" do
    assert {:ok, request} =
             "alice"
             |> Capabilities.greeter_request("Alice")
             |> AgentDefinition.new()

    entry = %{
      key: request.id,
      definition: request.definition,
      initial_state: request.initial_state
    }

    assert {:ok,
            %AgentView{
              id: "alice",
              name: "Alice",
              source: :data_defined,
              status: :dormant,
              agent_type_id: "agents/core/v1",
              schema_id: "schemas/greeter/v1",
              initial_state: %{
                "label" => "Alice",
                "greetings" => 0,
                "last_message" => nil,
                "last_response" => nil
              },
              operations: [
                %{
                  "signal_type" => "agent.greet",
                  "action_id" => "actions/greet/v1",
                  "input" => %{"message" => "string"}
                }
              ]
            } = view} = AgentView.project(entry)

    assert public_document?(AgentView.to_map(view))
  end

  test "applies committed state without storing an Agent process" do
    assert {:ok, request} =
             "alice"
             |> Capabilities.greeter_request("Alice")
             |> AgentDefinition.new()

    entry = %{
      key: request.id,
      definition: request.definition,
      initial_state: request.initial_state
    }

    assert {:ok, view} = AgentView.project(entry)

    assert {:ok, agent} =
             Jido.Agent.instantiate(request.definition,
               id: "runtime/jidoka/alice",
               state: %{
                 label: "Alice",
                 greetings: 1,
                 last_message: "Hello",
                 last_response: "Hello from Alice!"
               }
             )

    assert {:ok,
            %AgentView{
              id: "alice",
              status: :running,
              state: %{
                "label" => "Alice",
                "greetings" => 1,
                "last_message" => "Hello",
                "last_response" => "Hello from Alice!"
              }
            }} = AgentView.apply_agent(view, agent)

    refute Map.has_key?(Map.from_struct(view), :pid)
  end

  test "uses the same view shape for a compiled topology member" do
    entry = %{
      key: :assistant,
      module: Jidoka.Agents.Assistant,
      initial_state: %{answer: ""}
    }

    assert {:ok,
            %AgentView{
              id: "assistant",
              source: :compiled,
              agent_type_id: "agents/jidoka-assistant/v1",
              status: :dormant,
              state: nil
            }} = AgentView.project(entry)
  end

  defp public_document?(value)
       when is_nil(value) or is_boolean(value) or is_number(value) or is_binary(value),
       do: true

  defp public_document?(value) when is_list(value), do: Enum.all?(value, &public_document?/1)

  defp public_document?(value) when is_map(value) and not is_struct(value) do
    Enum.all?(value, fn {key, item} -> is_binary(key) and public_document?(item) end)
  end

  defp public_document?(_value), do: false
end
