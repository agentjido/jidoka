defmodule Jidoka.Agents.OperatorReasoningPolicyTest do
  use ExUnit.Case, async: false

  @moduletag :unit

  alias Jido.AI.Agent.Plugin
  alias Jido.AI.Reasoning.ReAct
  alias Jido.AI.Reasoning.ReAct.Actions.ResolveToolReview
  alias Jido.AI.Toolset
  alias Jido.Plugin.Input

  alias Jidoka.Agents.Operator.{InspectSystem, Reasoning, Recall, Remember, RunLua}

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

    start_request = Function.capture(Reasoning.step_action("start_request"), :run, 2)
    context = %{plugin_inputs: %{Plugin => %Input{prepared: %{tools: tools, defaults: %{}}}}}
    private_context = Map.put(context, :jidoka_operator_dm_id, "private-room")

    assert {:ok, shared} = start_request.(%{request: request}, context)
    assert shared.tool_selection.visible == [run_lua]
    assert shared.tool_selection.review == [run_lua]
    assert Enum.sort(shared.tool_selection.hidden) == Enum.sort(private_names)

    assert {:ok, private} = start_request.(%{request: request}, private_context)
    assert private.tool_selection.visible == Toolset.names(tools -- [Recall])
    assert private.tool_selection.review == [Remember.name(), run_lua]
    assert private.tool_selection.hidden == [Recall.name()]

    for turn <- [shared, private] do
      routes = %{tools: :run_authorized_tools}

      for decision <- ["denied", "expired"] do
        assert {:ok, %{kind: :complete}} =
                 ResolveToolReview.run(
                   %{
                     turn: %{turn | review_id: "test"},
                     routes: routes,
                     decision: %{selected: decision}
                   },
                   %{}
                 )
      end

      assert {:ok, %{kind: :tools, target: :run_authorized_tools}} =
               ResolveToolReview.run(
                 %{
                   turn: %{turn | review_id: "test"},
                   routes: routes,
                   decision: %{selected: "approved"}
                 },
                 %{}
               )

      assert %{
               max_model_calls: 4,
               max_tool_rounds: 2,
               max_tool_calls: 3,
               flow: %{id: "jidoka/agents/operator/reasoning", vsn: 1}
             } = turn
    end
  end

  test "both Flows accept the last permitted reply but only the Operator hides private tools" do
    {:ok, _} = Application.ensure_all_started(:jido)
    Mimic.set_mimic_global()
    caller = self()

    Mimic.stub(ReqLLM, :generate_text, fn model, messages, opts ->
      send(caller, {:offered, Enum.map(opts[:tools] || [], & &1.name)})

      {:ok,
       %ReqLLM.Response{
         id: "final",
         model: model,
         context: messages,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("Done")
       }}
    end)

    context = %{
      plugin_inputs: %{Plugin => %Input{prepared: %{tools: [Remember, RunLua], defaults: %{}}}}
    }

    request = %{
      input: "Check",
      model: "openai:gpt-5-mini",
      stream: false,
      limits: %{model_calls: 1}
    }

    for {flow, visible} <- [
          {Reasoning, [RunLua.name()]},
          {ReAct, [Remember.name(), RunLua.name()]}
        ] do
      assert {:ok, %{response: %{output: "Done"}}} = Jido.Exec.run(flow, request, context)
      assert_receive {:offered, tools}
      assert Enum.sort(tools) == Enum.sort(visible)
      refute_received {:offered, _}
    end
  end
end
