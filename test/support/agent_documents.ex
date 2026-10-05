defmodule JidokaTest.AgentDocuments do
  @moduledoc false

  alias Jidoka.Seeds

  def greeter(id, display_name) do
    {:ok, template} = Seeds.agent_document("alice")

    template
    |> Map.put("id", id)
    |> Map.put("name", display_name)
    |> Map.put("description", "A data-defined Jidoka greeting Agent")
    |> put_in(["initial_state", "label"], display_name)
  end

  def counter(id, display_name, initial_state \\ %{}) do
    state =
      Map.merge(
        %{"label" => display_name, "count" => 0, "last_change" => 0},
        initial_state
      )

    %{
      "type" => "jidoka.agent",
      "version" => 1,
      "id" => id,
      "name" => display_name,
      "description" => "A test counter Agent",
      "schema" => %{
        "$schema" => "https://json-schema.org/draft/2020-12/schema",
        "type" => "object",
        "title" => "Counter state",
        "additionalProperties" => false,
        "properties" => %{
          "label" => %{"type" => "string"},
          "count" => %{"type" => "integer"},
          "last_change" => %{"type" => "integer"}
        },
        "required" => ["label", "count", "last_change"]
      },
      "initial_state" => state,
      "metadata" => %{"kind" => "counter"},
      "routes" => [
        %{
          "signal_type" => "counter.increment",
          "action_id" => "actions/increment/v1",
          "defaults" => %{"amount" => 2},
          "priority" => 0
        },
        %{
          "signal_type" => "counter.reset",
          "action_id" => "actions/reset-counter/v1",
          "defaults" => %{},
          "priority" => 0
        }
      ]
    }
  end
end
