defmodule Jidoka.Agents.Operator.Reasoning do
  @moduledoc "Runs The Operator's model, tool, and review loop."

  alias Jido.AI.Agent.Plugin
  alias Jido.AI.Reasoning.Actions.{GuardInput, StartRequest}
  alias Jido.AI.Reasoning.ReAct
  alias Jido.AI.Reasoning.ReAct.Actions.{Advance, ExpandNext, FinishLoop, Initialize}
  alias Jido.AI.Toolset
  alias Jido.Joi

  use Jido.Flow,
    id: "jidoka/agents/operator/reasoning",
    vsn: 1,
    name: "operator_reasoning",
    description: "The Operator's ReAct loop",
    schema: ReAct.schema(),
    output_schema: ReAct.output_schema()

  flow do
    step "start_request", request <- input(), inline: [context: context] do
      limits = request.limits

      request =
        if Map.has_key?(context, :jidoka_operator_dm_id) do
          request
        else
          private_tools =
            context
            |> Plugin.prepared_tools()
            |> Toolset.names()
            |> Enum.filter(
              &(&1 in ["remember_note", "recall_note", "inspect_system", "run_inventory_lua"])
            )

          update_in(request.tool_policy, fn policy ->
            %{
              policy
              | hidden: Enum.uniq(policy.hidden ++ private_tools),
                review: policy.review -- private_tools
            }
          end)
        end

      request
      |> Map.drop([:limits, :context])
      |> Map.merge(%{
        max_model_calls: limits.model_calls,
        max_tool_rounds: limits.tool_rounds,
        max_tool_calls: limits.tool_calls,
        max_retries: limits.retries,
        max_elapsed_ms: limits.elapsed_ms,
        max_input_tokens: limits.input_tokens,
        max_output_tokens: limits.output_tokens,
        max_total_tokens: limits.total_tokens,
        max_total_cost: limits.total_cost,
        max_output_chars: limits.output_chars,
        max_tool_output_bytes: limits.tool_output_bytes
      })
      |> Map.put(:context_window, request.context)
      |> Map.put(:flow, %{id: "jidoka/agents/operator/reasoning", vsn: 1})
      |> StartRequest.run(context)
    end

    step "input_guard",
      action: GuardInput,
      params: %{turn: result("start_request")}

    step "initialize",
      action: Initialize,
      params: %{turn: result("start_request"), guard: result("input_guard")}

    iterate "loop" do
      state(Joi.map(), initial: result("initialize"))
      action(Advance)
      params(%{state: state()})
      update(body_result())
      while(state(:done) == false)
      # Allow all 64 model calls accepted by ReAct, plus the final stop.
      max_iterations(65)
    end

    invoke "continuation",
      decision: FinishLoop,
      expander: ExpandNext,
      params: %{state: result("loop", :state)}

    output result("continuation")
  end
end
