defmodule JidokaWeb.Chat.Message do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI
  alias JidokaWeb.Chat.{RichText, Room}

  attr :id, :string, required: true
  attr :author, :string, required: true
  attr :kind, :atom, required: true
  attr :text, :string, default: ""
  attr :role, :string, default: nil
  attr :time, :string, default: nil
  attr :timestamp, :string, default: nil
  attr :receipt, :string, default: nil
  attr :state, :atom, default: nil
  attr :truncated, :boolean, default: false
  slot :reply_context
  slot :inner_block
  slot :actions
  slot :footer

  def row(assigns) do
    ~H"""
    <UI.Chat.message
      id={@id}
      author={@author}
      role={Room.role(@kind)}
      initials={Room.initials(@author, @kind)}
      description={@role}
      time={(@timestamp && timestamp_label(@timestamp)) || @time}
      datetime={@timestamp}
      text={plain_text(@text, @state, @truncated)}
      state={ui_state(@state)}
      data-message-state={@state}
    >
      <:receipt :if={@state == :stopped}><small>Stopped</small></:receipt>
      <:receipt :if={@receipt}>
        <span
          class="jidoka-chat-receipt"
          data-state={if(@state == :failed, do: "failed", else: "delivered")}
          data-receipt
        >
          {@receipt}
        </span>
      </:receipt>
      <:actions :if={@actions != []}>{render_slot(@actions)}</:actions>
      <:quote :if={@reply_context != []}>
        <div class="jidoka-chat-context" data-reply-context>
          <div class="jidoka-chat-context__text">{render_slot(@reply_context)}</div>
        </div>
      </:quote>
      <RichText.markdown
        :if={@text != "" && is_nil(plain_text(@text, @state, @truncated))}
        text={@text}
      />
      {render_slot(@inner_block)}
      <:details :if={@footer != []}>
        <div class="jidoka-chat-actions chat-message-footer">{render_slot(@footer)}</div>
      </:details>
    </UI.Chat.message>
    """
  end

  # Streaming and truncated text stays plain. Complete text renders as Markdown.
  defp plain_text("", _state, _truncated), do: nil
  defp plain_text(text, :streaming, _truncated), do: text
  defp plain_text(text, _state, true), do: text <> "…"
  defp plain_text(_text, _state, _truncated), do: nil

  defp ui_state(state) when state in [:streaming, :edited, :failed], do: Atom.to_string(state)
  defp ui_state(_state), do: "ready"

  defp timestamp_label(value) do
    case DateTime.from_iso8601(value) do
      {:ok, time, _offset} -> Calendar.strftime(time, "%b %-d, %H:%M UTC")
      {:error, _reason} -> value
    end
  end

  attr :id, :string, required: true
  attr :actions, :list, required: true

  def action_menu(assigns) do
    ~H"""
    <UI.Chat.action_menu id={@id} label="Message actions">
      <:icon><.icon name="hero-ellipsis-horizontal" class="size-5" /></:icon>
      <:item :for={action <- @actions} label={action} click="noop" disabled />
    </UI.Chat.action_menu>
    """
  end

  attr :label, :string, required: true
  attr :count, :integer, required: true

  def reaction(assigns) do
    ~H"""
    <UI.Chat.reactions>
      <:item emoji="👍" label={@label} count={@count} />
    </UI.Chat.reactions>
    """
  end

  attr :id, :string, required: true
  attr :count, :integer, required: true
  attr :patch, :string, default: nil
  attr :href, :string, default: nil

  def thread_link(assigns) do
    ~H"""
    <UI.Navigation.link
      :if={@patch || @href}
      id={@id}
      patch={@patch}
      href={@href}
      variant="quiet"
      class="jidoka-chat-thread-link"
    >
      {thread_label(@count)}
    </UI.Navigation.link>
    <span :if={!@patch && !@href} id={@id} class="jidoka-chat-thread-link">
      {thread_label(@count)}
    </span>
    """
  end

  defp thread_label(0), do: "Open thread"
  defp thread_label(1), do: "1 reply"
  defp thread_label(count), do: "#{count} replies"

  attr :name, :string, required: true
  attr :id, :string, default: nil

  def typing(assigns) do
    ~H"""
    <UI.Chat.activity_status id={@id}>{@name} is typing</UI.Chat.activity_status>
    """
  end
end
