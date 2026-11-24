defmodule JidokaWeb.Chat.Thread do
  @moduledoc false
  use JidokaWeb, :html

  attr :id, :string, required: true
  attr :title, :string, default: "Thread"
  attr :label, :string, default: "Room thread"
  attr :reply_count, :integer, default: nil
  attr :return_to, :string, default: nil
  slot :inner_block, required: true

  def panel(assigns) do
    ~H"""
    <aside id={@id} class="chat-thread-panel" aria-labelledby={"#{@id}-title"}>
      <header class="chat-panel-header">
        <div>
          <p>{@label}</p><h2 id={"#{@id}-title"}>{@title}</h2>
        </div>
        <span :if={!is_nil(@reply_count)} class="chat-panel-count">
          {@reply_count} {if(@reply_count == 1, do: "reply", else: "replies")}
        </span>
        <.link
          :if={@return_to}
          id="chat-back-to-room"
          patch={@return_to}
          class="chat-panel-close"
          aria-label="Back to conversation"
          title="Back to conversation"
        >
          <.icon name="hero-x-mark" class="size-5" />
        </.link>
      </header>
      {render_slot(@inner_block)}
    </aside>
    """
  end

  attr :id, :string, required: true
  attr :status, :string, default: nil

  def outcome(assigns) do
    ~H"""
    <div id={@id} class="chat-preview-actions chat-thread-outcome">
      <button type="button" disabled>Post summary to room</button>
      <button type="button" disabled>Resolve thread</button>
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
