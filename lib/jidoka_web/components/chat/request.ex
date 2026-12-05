defmodule JidokaWeb.Chat.Request do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI

  attr :id, :string, required: true
  attr :message_id, :string, required: true
  attr :card, :map, required: true

  def interaction(assigns) do
    ~H"""
    <UI.Chat.request_card
      :if={@card["kind"] in ["decision", "summary"]}
      id={@id}
      title={@card["title"]}
      kind={if(@card["kind"] == "decision", do: "decision", else: "result")}
      status={status(@card)}
      tone={if(@card["kind"] == "decision" && !@card["selected"], do: "info", else: "neutral")}
    >
      <p>{@card["body"]}</p>
      <.facts
        :if={@card["rows"] != []}
        entries={Enum.map(@card["rows"], &{&1["label"], &1["value"]})}
      />
      <:actions :if={@card["can_respond"] && !@card["selected"] && @card["options"] != []}>
        <div role="group" aria-label="Reply options" class="jidoka-chat-actions">
          <UI.Button.button
            :for={option <- @card["options"]}
            variant="secondary"
            phx-click="respond-to-card"
            phx-value-message={@message_id}
            phx-value-option={option["id"]}
          >
            {option["label"]}
          </UI.Button.button>
        </div>
      </:actions>
      <:feedback :if={@card["selected"]}>
        <span id={@id <> "-selected"} class="jidoka-chat-selected">
          <UI.Feedback.status_indicator state="complete" label="Selected" />
          <strong>{@card["selected"]}</strong>
        </span>
      </:feedback>
    </UI.Chat.request_card>
    """
  end

  defp status(%{"kind" => "decision", "selected" => selected}) when not is_nil(selected),
    do: "Answered"

  defp status(%{"kind" => "decision"}), do: "Decision"
  defp status(_card), do: nil

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :subject, :string, required: true
  attr :state, :string, required: true
  attr :actions, :list, required: true
  slot :inner_block, required: true

  def card(assigns) do
    ~H"""
    <UI.Chat.request_card id={@id} title={@title} kind="permission" status={@state} tone="warning">
      <p><strong>{@subject}</strong></p>
      {render_slot(@inner_block)}
      <:actions>
        <UI.Button.button
          :for={{action, index} <- Enum.with_index(@actions)}
          variant={if(index == 0, do: "primary", else: "secondary")}
          disabled
        >
          {action}
        </UI.Button.button>
      </:actions>
    </UI.Chat.request_card>
    """
  end

  attr :entries, :list, required: true

  def facts(assigns) do
    ~H"""
    <UI.Data.facts data-request-facts>
      <:item :for={{label, value} <- @entries} label={label}>{value}</:item>
    </UI.Data.facts>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :state, :string, required: true
  attr :rows, :list, required: true
  attr :action, :string, required: true

  def result(assigns) do
    ~H"""
    <UI.Chat.request_card id={@id} title={@title} status={@state} tone="success">
      <UI.Chat.steps label={@title}>
        <:step :for={{label, note, total} <- @rows} title={label} detail={note}>
          <strong data-result-count>{total}</strong>
        </:step>
      </UI.Chat.steps>
      <:actions>
        <UI.Button.button variant="secondary" disabled>{@action}</UI.Button.button>
      </:actions>
    </UI.Chat.request_card>
    """
  end
end
