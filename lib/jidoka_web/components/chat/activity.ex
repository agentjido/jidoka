defmodule JidokaWeb.Chat.Activity do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :detail, :string, default: nil
  attr :kind, :string, values: ~w(analysis sources activity), default: "activity"
  attr :open, :boolean, default: false
  slot :inner_block, required: true

  def disclosure(assigns) do
    ~H"""
    <UI.Chat.disclosure id={@id} title={@title} summary={@detail} kind={@kind} open={@open}>
      {render_slot(@inner_block)}
    </UI.Chat.disclosure>
    """
  end

  attr :steps, :list, required: true

  def steps(assigns) do
    ~H"""
    <UI.Chat.steps label="Agent work">
      <:step
        :for={{name, description, state} <- @steps}
        title={name}
        detail={description}
        state={ui_state(state)}
        status={String.capitalize(to_string(state))}
      />
    </UI.Chat.steps>
    """
  end

  defp ui_state(:done), do: "complete"
  defp ui_state(:failed), do: "failed"
  defp ui_state(:canceled), do: "incomplete"
  defp ui_state(:blocked), do: "warning"
end
