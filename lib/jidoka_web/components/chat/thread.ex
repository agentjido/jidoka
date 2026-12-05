defmodule JidokaWeb.Chat.Thread do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI

  attr :id, :string, required: true
  attr :title, :string, default: "Thread"
  attr :label, :string, default: "Room thread"
  attr :reply_count, :integer, default: nil
  attr :return_to, :string, default: nil
  slot :inner_block, required: true

  def panel(assigns) do
    ~H"""
    <aside id={@id} class="chat-thread-panel" aria-label={@title}>
      <UI.Chat.room_header title={@title} description={@label}>
        <:actions>
          <UI.Badge.badge :if={!is_nil(@reply_count)}>
            {@reply_count} {if(@reply_count == 1, do: "reply", else: "replies")}
          </UI.Badge.badge>
          <UI.Navigation.link
            :if={@return_to}
            id="chat-back-to-room"
            patch={@return_to}
            variant="quiet"
            class="jidoka-chat-trigger"
            aria-label="Back to conversation"
            title="Back to conversation"
          >
            <.icon name="hero-x-mark" class="size-5" />
          </UI.Navigation.link>
        </:actions>
      </UI.Chat.room_header>
      {render_slot(@inner_block)}
    </aside>
    """
  end

  attr :id, :string, required: true
  attr :status, :string, default: nil

  def outcome(assigns) do
    ~H"""
    <div id={@id} class="jidoka-chat-actions chat-thread-outcome">
      <UI.Button.button variant="secondary" disabled>Post summary to room</UI.Button.button>
      <UI.Button.button variant="quiet" disabled>Resolve thread</UI.Button.button>
      <p :if={@status} role="status">{@status}</p>
    </div>
    """
  end

  attr :active, :boolean, required: true
  attr :return_to, :string, required: true
  attr :reply_count, :integer, default: nil
  slot :inner_block, required: true

  def conversation(assigns) do
    ~H"""
    <.panel :if={@active} id="chat-thread-panel" return_to={@return_to} reply_count={@reply_count}>
      {render_slot(@inner_block)}
    </.panel>
    <div :if={!@active} class="chat-room-body">{render_slot(@inner_block)}</div>
    """
  end
end
