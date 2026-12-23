defmodule JidokaTest.Agents.ReviewFlow do
  @moduledoc false

  use Jido.Flow,
    name: "review_draft",
    schema: Jido.Joi.object(%{input: Jido.Joi.string()}),
    output_schema:
      Jido.Joi.object(%{
        state: Jido.Joi.object(%{count: Jido.Joi.integer()}),
        reply: Jido.Joi.object(%{output: Jido.Joi.string()})
      })

  flow do
    await("draft", event: "review.answer", match: %{ticket: "private-match"})
    await("release", event: "review.answer", match: %{ticket: "private-match"}, needs: ["draft"])

    step "finish", [first <- result("draft"), second <- result("release"), context <- context()] do
      count = context.agent_state.count + 1

      {:ok,
       %{state: %{count: count}, reply: %{output: "#{count} #{first.choice} #{second.choice}"}}}
    end

    output(result("finish"))
  end
end
