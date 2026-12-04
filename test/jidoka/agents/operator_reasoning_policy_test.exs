defmodule Jidoka.Agents.OperatorReasoningPolicyTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jido.AI.Agent.Plugin
  alias Jido.AI.Toolset
  alias Jido.Plugin.Input

  alias Jidoka.Agents.Operator.{
    InspectSystem,
    Recall,
    Reasoning,
    Remember,
    RunLua
  }

  test "limits group tools while retaining the private Chat review policy" do
    tools = [Remember, Recall, InspectSystem, RunLua]
    private_names = Toolset.names([Remember, Recall, InspectSystem])
    run_lua = RunLua.name()

    assert {:ok, request} =
             Jido.Joi.parse(Reasoning.schema(), %{
               input: "Review the release.",
               limits: %{model_calls: 4, tool_rounds: 2, tool_calls: 3},
               tool_policy: %{hidden: [Recall.name()], review: [Remember.name(), run_lua]}
             })

    step = Reasoning.step_action("start_request")
    context = %{plugin_inputs: %{Plugin => %Input{prepared: %{tools: tools, defaults: %{}}}}}
    private_context = Map.put(context, :jidoka_operator_dm_id, "private-room")

    assert {:ok, shared} = apply(step, :run, [%{request: request}, context])
    assert shared.tool_selection.visible == [run_lua]
    assert shared.tool_selection.review == [run_lua]
    assert Enum.sort(shared.tool_selection.hidden) == Enum.sort(private_names)

    assert {:ok, private} = apply(step, :run, [%{request: request}, private_context])
    assert private.tool_selection.visible == Toolset.names(tools -- [Recall])
    assert private.tool_selection.review == [Remember.name(), run_lua]
    assert private.tool_selection.hidden == [Recall.name()]

    for turn <- [shared, private] do
      assert %{
               max_model_calls: 4,
               max_tool_rounds: 2,
               max_tool_calls: 3,
               flow: %{id: "jidoka/agents/operator/reasoning", vsn: 1}
             } = turn
    end
  end
end
