defmodule JidokaWeb.Chat.Message do
  @moduledoc false
  use JidokaWeb, :html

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
    <article id={@id} class={["chat-message", @state && "chat-message-#{@state}"]}>
      <Room.avatar name={@author} kind={@kind} />
      <div class="chat-message-body">
        <header class="chat-message-meta">
          <strong>{@author}</strong>
          <span :if={@role} class="chat-message-role">{@role}</span>
          <time :if={@timestamp} datetime={@timestamp} title={@timestamp}>
            {timestamp_label(@timestamp)}
          </time>
          <span :if={@time}>{@time}</span>
          <span
            :if={@state in [:edited, :stopped]}
            class={"chat-message-status chat-status-#{@state}"}
          >
            {String.capitalize(to_string(@state))}
          </span>
          <span :if={@receipt} class="chat-message-receipt">
            <.icon
              name={if(@state == :failed, do: "hero-exclamation-circle", else: "hero-check")}
              class="size-3.5"
            />
            {@receipt}
          </span>
          {render_slot(@actions)}
        </header>
        <div :if={@reply_context != []} class="chat-reply-context">
          <.icon name="hero-arrow-uturn-left" class="size-4" /> {render_slot(@reply_context)}
        </div>
        <div
          :if={@text != ""}
          class={["chat-message-content", @state == :streaming && "chat-message-streaming"]}
        >
          <%= cond do %>
            <% @state == :streaming -> %>
              <p class="whitespace-pre-wrap">{@text}</p>
            <% @truncated -> %>
              <p class="whitespace-pre-wrap">{@text}…</p>
            <% true -> %>
              <RichText.markdown text={@text} />
          <% end %>
          <span :if={@state == :streaming} class="chat-streaming-caret" aria-hidden="true"></span>
        </div>
        {render_slot(@inner_block)}
        <div :if={@footer != []} class="chat-message-footer">{render_slot(@footer)}</div>
      </div>
    </article>
    """
  end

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
    <details id={@id} class="chat-message-menu">
      <summary aria-label="Message actions" title="Message actions">
        <.icon name="hero-ellipsis-horizontal" class="size-5" />
      </summary>
      <ul aria-label="Example message actions">
        <li :for={action <- @actions}>
          <button type="button" disabled>{action}</button>
        </li>
      </ul>
    </details>
    """
  end

  attr :label, :string, required: true
  attr :count, :integer, required: true

  def reaction(assigns) do
    ~H"""
    <span class="chat-reaction" aria-label={"#{@count} #{@label} reactions"}>
      <.icon name="hero-hand-thumb-up" class="size-3.5" /> {@count}
    </span>
    """
  end

  attr :id, :string, required: true
  attr :count, :integer, required: true
  attr :patch, :string, default: nil
  attr :href, :string, default: nil

  def thread_link(assigns) do
    ~H"""
    <.link :if={@patch || @href} id={@id} patch={@patch} href={@href} class="chat-thread-link">
      <.icon name="hero-chat-bubble-bottom-center-text" class="size-4" /> {thread_label(@count)}
    </.link>
    <span :if={!@patch && !@href} id={@id} class="chat-thread-link">
      <.icon name="hero-chat-bubble-bottom-center-text" class="size-4" /> {thread_label(@count)}
    </span>
    """
  end

  defp thread_label(0), do: "Open thread"
  defp thread_label(1), do: "1 reply"
  defp thread_label(count), do: "#{count} replies"

  attr :name, :string, required: true

  def typing(assigns) do
    ~H"""
    <div class="chat-typing" role="status">
      <Room.avatar name={@name} kind={:agent} />
      <span class="chat-typing-dots" aria-hidden="true"><i></i><i></i><i></i></span>
      <span>{@name} is typing</span>
    </div>
    """
  end
end
