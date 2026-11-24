defmodule JidokaWeb.Chat.Activity do
  @moduledoc false
  use JidokaWeb, :html

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :detail, :string, default: nil
  attr :icon, :string, default: "hero-clock"
  attr :tone, :atom, default: :normal
  attr :open, :boolean, default: false
  slot :inner_block, required: true

  def disclosure(assigns) do
    ~H"""
    <details id={@id} class={["chat-disclosure", "chat-disclosure-#{@tone}"]} open={@open}>
      <summary>
        <.icon name={@icon} class="size-4" />
        <strong>{@title}</strong>
        <small :if={@detail}>{@detail}</small>
        <.icon name="hero-chevron-down" class="chat-disclosure-chevron size-4" />
      </summary>
      <div class="chat-disclosure-content">{render_slot(@inner_block)}</div>
    </details>
    """
  end

  attr :steps, :list, required: true

  def steps(assigns) do
    ~H"""
    <ul class="chat-steps" aria-label="Agent work">
      <li :for={{name, description, state} <- @steps}>
        <div><strong>{name}</strong><small>{description}</small></div>
        <span class={"chat-step-state chat-step-#{state}"}>
          <.icon name={state_icon(state)} class="size-4" /> {String.capitalize(to_string(state))}
        </span>
      </li>
    </ul>
    """
  end

  defp state_icon(:done), do: "hero-check-circle"
  defp state_icon(:failed), do: "hero-x-circle"
  defp state_icon(:canceled), do: "hero-minus-circle"
  defp state_icon(:blocked), do: "hero-exclamation-circle"
end
