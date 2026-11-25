defmodule Jidoka.Agents.Operator.RunLua do
  @moduledoc false

  alias Jidoka.Agents.Operator.RunInventoryLua

  # Durable checkpoints can contain the original Action module. Keep its
  # implementation loadable while using RunLua in new Agent definitions.
  use Jido.Action,
    id: "jidoka/agents/operator/run-inventory-lua",
    name: "run_lua",
    description: RunInventoryLua.description(),
    schema: RunInventoryLua.schema()

  @impl Jido.Action
  defdelegate run(params, context), to: RunInventoryLua
end
