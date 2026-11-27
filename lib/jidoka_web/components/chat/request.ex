defmodule JidokaWeb.Chat.Request do
  @moduledoc false
  use JidokaWeb, :html

  alias JidokaWeb.Chat.Activity

  attr :id, :string, required: true
  attr :message_id, :string, required: true
  attr :card, :map, required: true

  def interaction(assigns) do
    ~H"""
    <Activity.disclosure
      :if={@card["kind"] == "decision"}
      id={@id}
      title={@card["title"]}
      detail={if(@card["selected"], do: "Answered", else: "Decision")}
      icon="hero-chat-bubble-left-right"
      tone={:request}
      open
    >
      <.interaction_content message_id={@message_id} card={@card} />
    </Activity.disclosure>
    <section
      :if={@card["kind"] == "summary"}
      id={@id}
      class="chat-result chat-interaction-summary"
      aria-labelledby={@id <> "-title"}
    >
      <div class="chat-result-header">
        <h3 id={@id <> "-title"}>{@card["title"]}</h3>
      </div>
      <.interaction_content message_id={@message_id} card={@card} />
    </section>
    """
  end

  attr :message_id, :string, required: true
  attr :card, :map, required: true

  defp interaction_content(assigns) do
    ~H"""
    <p>{@card["body"]}</p>
    <.facts :if={@card["rows"] != []} entries={Enum.map(@card["rows"], &{&1["label"], &1["value"]})} />
    <p :if={@card["selected"]} class="chat-interaction-selected" role="status">
      <.icon name="hero-check-circle" class="size-4" />
      <span>Selected <strong>{@card["selected"]}</strong></span>
    </p>
    <div
      :if={@card["can_respond"] && !@card["selected"] && @card["options"] != []}
      class="chat-interaction-actions"
      role="group"
      aria-label="Reply options"
    >
      <button
        :for={option <- @card["options"]}
        type="button"
        phx-click="respond-to-card"
        phx-value-message={@message_id}
        phx-value-option={option["id"]}
      >
        {option["label"]}
      </button>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :subject, :string, required: true
  attr :state, :string, required: true
  attr :actions, :list, required: true
  attr :open, :boolean, default: true
  slot :inner_block, required: true

  def card(assigns) do
    ~H"""
    <Activity.disclosure
      id={@id}
      title={@title}
      detail={@state}
      icon="hero-shield-check"
      tone={:request}
      open={@open}
    >
      <h3 class="chat-card-title">{@subject}</h3>
      {render_slot(@inner_block)}
      <div class="chat-preview-actions">
        <button :for={action <- @actions} type="button" disabled>{action}</button>
      </div>
    </Activity.disclosure>
    """
  end

  attr :entries, :list, required: true

  def facts(assigns) do
    ~H"""
    <dl class="chat-request-facts">
      <div :for={{label, value} <- @entries}>
        <dt>{label}</dt><dd>{value}</dd>
      </div>
    </dl>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :state, :string, required: true
  attr :rows, :list, required: true
  attr :action, :string, required: true

  def result(assigns) do
    ~H"""
    <div id={@id} class="chat-result">
      <div class="chat-result-header"><strong>{@title}</strong><span>{@state}</span></div>
      <ul class="chat-steps">
        <li :for={{label, note, total} <- @rows}>
          <div><strong>{label}</strong><small>{note}</small></div>
          <span class="chat-result-count">{total}</span>
        </li>
      </ul>
      <div class="chat-preview-actions"><button type="button" disabled>{@action}</button></div>
    </div>
    """
  end
end
