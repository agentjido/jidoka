defmodule Jidoka.Agents.Operator.InspectSystem do
  @moduledoc false

  alias Jido.Joi

  use Jido.Action,
    id: "jidoka/agents/operator/inspect-system",
    name: "inspect_system",
    description:
      "List saved Agent definitions or registered Actions through JidokaLink. Use next_offset to read the next page.",
    schema:
      Joi.object(
        %{
          section: Joi.enum(["agents", "actions"]) |> Joi.required(),
          offset: Joi.integer() |> Joi.min(0) |> Joi.default(0)
        },
        unrecognized_keys: :error
      )

  @impl Jido.Action
  def run(%{section: section} = params, %{
        agent_id: "operator",
        jidoka_operator_dm_id: room_id
      })
      when is_binary(room_id) and room_id != "" do
    # The host supplies Link to keep the Agent boundary independent of its client.
    link = Application.fetch_env!(:jidoka, :operator_link)
    link.operator_inventory(section, Map.get(params, :offset, 0))
  end

  def run(_params, _context), do: {:error, :operator_chat_required}
end
