defmodule JidokaWeb.Chat.Room do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI

  @doc "Returns the Jidoka UI message role for a chat author kind."
  def role(:agent), do: "agent"
  def role(_kind), do: "person"

  @doc "Returns avatar initials for a chat author."
  def initials(_name, :agent), do: "✦"
  def initials(name, _kind), do: String.first(name || "") || "?"

  attr :title, :string, required: true
  attr :kind, :atom, default: :group
  attr :title_level, :string, default: "h1"
  attr :members, :list, default: []
  slot :member_form
  slot :actions

  def header(assigns) do
    ~H"""
    <UI.Chat.room_header
      title={@title}
      title_level={@title_level}
      description={if(@members != [], do: member_summary(@members))}
      class="chat-room-header"
    >
      <:identity>
        <span class="jidoka-chat-room-mark" aria-hidden="true">
          <.icon name={if(@kind == :dm, do: "hero-sparkles", else: "hero-hashtag")} class="size-5" />
        </span>
      </:identity>
      <:actions>
        {render_slot(@actions)}
        <UI.Chat.participants
          :if={@members != [] || @member_form != []}
          id="chat-room-members"
        >
          <:trigger>
            <span class="jidoka-chat-room-avatars" aria-hidden="true">
              <.avatar :for={member <- Enum.take(@members, 3)} name={member.name} kind={member.kind} />
              <UI.Data.avatar :if={length(@members) > 3} initials={"+#{length(@members) - 3}"} />
            </span>
            <span class="jidoka-visually-hidden">Room members</span>
          </:trigger>
          <:actions :if={@member_form != []}>{render_slot(@member_form)}</:actions>
          <:person
            :for={member <- @members}
            name={member.name}
            initials={initials(member.name, member.kind)}
            kind={role(member.kind)}
            description={Map.get(member, :role)}
            presence={if(Map.get(member, :present?), do: "Available")}
          />
        </UI.Chat.participants>
      </:actions>
    </UI.Chat.room_header>
    """
  end

  defp member_summary(members) do
    member_count(members, :agent, "Agent", "Agents") <>
      " · " <> member_count(members, :human, "person", "people")
  end

  defp member_count(members, kind, singular, plural) do
    count = Enum.count(members, &(&1.kind == kind))
    "#{count} #{if(count == 1, do: singular, else: plural)}"
  end

  attr :name, :string, required: true
  attr :kind, :atom, required: true

  def avatar(assigns) do
    ~H"""
    <UI.Data.avatar initials={initials(@name, @kind)} data-object={role(@kind)} />
    """
  end

  attr :label, :string, required: true

  def divider(assigns) do
    ~H"""
    <UI.Chat.divider label={@label} />
    """
  end

  attr :label, :string, required: true

  def event(assigns) do
    ~H"""
    <UI.Chat.divider label={@label} data-room-event />
    """
  end

  attr :id, :string, required: true
  attr :form, :any, required: true
  attr :searched, :boolean, default: false
  attr :preview, :boolean, default: false
  slot :inner_block

  def search(assigns) do
    ~H"""
    <UI.Navigation.popover
      id={@id}
      title="Search this room"
      trigger_class="jidoka-chat-trigger"
      trigger_attrs={%{"aria-label" => "Search this room", "title" => "Search this room"}}
      data-searched={@searched && "true"}
    >
      <:trigger><.icon name="hero-magnifying-glass" class="size-5" /></:trigger>
      <.form for={@form} id={"#{@id}-form"} phx-submit={unless(@preview, do: "search-room")}>
        <.input
          field={@form[:terms]}
          type="search"
          label="Search messages"
          maxlength="160"
          required
          readonly={@preview}
        />
        <.button disabled={@preview}>Search</.button>
      </.form>
      {render_slot(@inner_block)}
    </UI.Navigation.popover>
    """
  end
end
