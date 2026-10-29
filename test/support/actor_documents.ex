defmodule JidokaTest.ActorDocuments do
  @moduledoc false

  alias Jidoka.Capabilities.Agents.{Counter, Greeter}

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

    document(id, display_name, "A data-defined Jidoka greeting Actor", Greeter, state)
  end

  def counter(id, display_name, initial_state \\ %{}) do
    data =
      Map.merge(
        %{"label" => display_name, "count" => 0, "last_change" => 0},
        initial_state
      )

    document(id, display_name, "A test counter Actor", Counter, %{data: data})
  end

  defp document(id, display_name, description, module, state) do
    definition = %{module.definition() | initial_state: state}
    {:ok, authored} = Jidoka.Capabilities.encode_agent(definition)
    {:ok, initial_state} = json_safe(state)

    %{
      "type" => "jidoka.actor",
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
