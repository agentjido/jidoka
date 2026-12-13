defmodule JidokaTest.OperatorArithmeticProcedure do
  @moduledoc false

  alias Jido.Joi
  alias Jidoka.Agents.Operator.RunLua

  @proof Joi.object(%{
           status: Joi.enum([:ok]) |> Joi.required(),
           script: Joi.string() |> Joi.required(),
           output: Joi.string() |> Joi.required(),
           value: Joi.integer() |> Joi.required()
         })

  use Jido.Flow,
    name: "operator_arithmetic_procedure",
    schema:
      Joi.object(%{
        left: Joi.integer() |> Joi.required(),
        right: Joi.integer() |> Joi.required(),
        offset: Joi.integer() |> Joi.required()
      }),
    output_schema:
      Joi.object(%{multiplication: Joi.required(@proof), addition: Joi.required(@proof)})

  flow do
    step "multiply", [left <- input(:left), right <- input(:right)],
      inline: [context: context, output_schema: @proof] do
      verify("return #{left} * #{right}", left * right, context)
    end

    step "add", [product <- result("multiply", :value), offset <- input(:offset)],
      inline: [context: context, output_schema: @proof] do
      verify("return #{product} + #{offset}", product + offset, context)
    end

    output %{multiplication: result("multiply"), addition: result("add")}
  end

  def grade(
        [
          %{status: :ok, script: "return 13 * 7", output: "91"},
          %{status: :ok, script: "return 91 + 4", output: "95"}
        ],
        "95"
      ),
      do: :pass

  def grade(_evidence, _answer), do: :fail

  defp verify(script, expected, context) do
    run = Map.get(context, :lua_runner, &RunLua.run/2)

    with {:ok, %{"text" => text}} <- run.(%{script: script}, context),
         {^expected, ""} <- Integer.parse(text) do
      {:ok, %{status: :ok, script: script, output: text, value: expected}}
    else
      {:error, reason} -> {:error, reason}
      _invalid -> {:error, :unverified_arithmetic_step}
    end
  end
end
