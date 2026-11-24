defmodule JidokaWeb.Chat.Room do
  @moduledoc false
  use JidokaWeb, :html

  attr :title, :string, required: true
  attr :kind, :atom, default: :group
  attr :members, :list, default: []
  slot :member_form
  slot :actions

  def header(assigns) do
    ~H"""
    <header class="chat-room-header">
      <div class="chat-room-identity">
        <span class="chat-room-mark" aria-hidden="true">
          <.icon name={if(@kind == :dm, do: "hero-sparkles", else: "hero-hashtag")} class="size-5" />
        </span>
        <div class="min-w-0">
          <h1>{@title}</h1>
          <p :if={@members != []}>
            {member_count(@members, :agent, "Agent", "Agents")} · {member_count(
              @members,
              :human,
              "person",
              "people"
            )}
          </p>
        </div>
      </div>
      <div class="chat-room-actions">
        {render_slot(@actions)}
        <details
          :if={@members != [] || @member_form != []}
          id="chat-room-members"
          class="chat-room-members"
        >
          <summary aria-label="Room members" title="Room members">
            <span class="chat-avatar-stack" aria-hidden="true">
              <.avatar :for={member <- Enum.take(@members, 3)} name={member.name} kind={member.kind} />
              <span :if={length(@members) > 3} class="chat-avatar">+{length(@members) - 3}</span>
            </span>
            <.icon name="hero-users" class="hidden size-5 sm:block" />
            <.icon name="hero-ellipsis-horizontal" class="size-5 sm:hidden" />
          </summary>
          <div class="chat-room-popover">
            <h2>In this room</h2>
            <ul class="chat-member-list">
              <li :for={member <- @members}>
                <.avatar name={member.name} kind={member.kind} />
                <span>
                  <strong>{member.name}</strong>
                  <small :if={Map.get(member, :role)}>{member.role}</small>
                </span>
                <span :if={Map.get(member, :present?)} class="chat-presence" aria-label="Available"></span>
              </li>
            </ul>
            {render_slot(@member_form)}
          </div>
        </details>
      </div>
    </header>
    """
  end

  defp member_count(members, kind, singular, plural) do
    count = Enum.count(members, &(&1.kind == kind))
    "#{count} #{if(count == 1, do: singular, else: plural)}"
  end

  attr :name, :string, required: true
  attr :kind, :atom, required: true

  def avatar(assigns) do
    ~H"""
    <span class={["chat-avatar", @kind == :agent && "chat-avatar-agent"]} aria-hidden="true">
      <%= if @kind == :agent do %>
        <.icon name="hero-sparkles" class="size-4" />
      <% else %>
        {String.first(@name) || "?"}
      <% end %>
    </span>
    """
  end

  attr :label, :string, required: true

  def divider(assigns) do
    ~H"""
    <div class="chat-date-divider"><span>{@label}</span></div>
    """
  end

  attr :icon, :string, default: "hero-clipboard-document-check"
  slot :inner_block, required: true

  def event(assigns) do
    ~H"""
    <div class="chat-room-event" role="status">
      <.icon name={@icon} class="size-4" /> {render_slot(@inner_block)}
    </div>
    """
  end

  attr :id, :string, required: true
  attr :form, :any, required: true
  attr :searched, :boolean, default: false
  attr :preview, :boolean, default: false
  slot :inner_block

  def search(assigns) do
    ~H"""
    <details id={@id} class="chat-room-search" open={@searched}>
      <summary aria-label="Search this room" title="Search this room">
        <.icon name="hero-magnifying-glass" class="size-5" />
      </summary>
      <div class="chat-room-popover">
        <.form for={@form} id={"#{@id}-form"} phx-submit={unless(@preview, do: "search-room")}>
          <.input
            field={@form[:terms]}
            type="search"
            label="Search messages"
            maxlength="160"
            required
            readonly={@preview}
          />
          <button type="submit" class="chat-thread-link" disabled={@preview}>Search</button>
        </.form>
        {render_slot(@inner_block)}
      </div>
    </details>
    """
  end
end
