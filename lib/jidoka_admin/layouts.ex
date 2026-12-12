defmodule JidokaAdmin.Layouts do
  @moduledoc false
  use Phoenix.Component

  import Jidoka.UIWeb.Components.Icon, only: [icon: 1]

  alias Jidoka.UI
  alias JidokaAdmin.Contexts
  alias Phoenix.LiveView.JS

  @context_icons %{
    accounts: "hero-user-circle",
    agents: "hero-cpu-chip",
    chat: "hero-chat-bubble-left-right",
    inference: "hero-sparkles",
    realm: "hero-folder",
    runtime: "hero-queue-list",
    settings: "hero-cog-6-tooth",
    storage: "hero-circle-stack",
    system: "hero-server-stack"
  }

  @inspection [
    {:sessions, "Headless sessions", "hero-clock"},
    {:traces, "Agent traces", "hero-bars-arrow-down"},
    {:failures, "Failure inbox", "hero-exclamation-triangle"},
    {:find, "Find by ID", "hero-magnifying-glass"},
    {:access, "Access inspector", "hero-key"},
    {:diagnostics, "Diagnostic export", "hero-arrow-down-tray"}
  ]

  attr :flash, :map, required: true
  attr :page, :atom, required: true
  attr :prefix, :string, default: nil
  attr :studio, :boolean, default: false
  slot :inner_block, required: true

  def app(assigns) do
    assigns =
      assign(assigns,
        admin_prefix: assigns.prefix,
        context_icons: @context_icons,
        inspection: @inspection,
        current_label: navigation_label(assigns.page),
        close_menu: JS.set_attribute({"aria-expanded", "false"}, to: "#admin-menu-toggle")
      )

    ~H"""
    <UI.Theme.scope id="jidoka-admin" class="jidoka-admin" palette="plum">
      <UI.Button.button
        id="admin-menu-toggle"
        class="jidoka-admin-menu-toggle"
        variant="quiet"
        aria-label="Admin menu"
        aria-controls="admin-sidebar"
        aria-expanded="false"
        phx-click={JS.toggle_attribute({"aria-expanded", "true", "false"})}
      >
        <:start_icon><.icon name="hero-bars-3" class="size-5" aria-hidden="true" /></:start_icon>
        <span class="jidoka-admin-menu-label">
          <span>Jidoka Admin</span>
          <span class="jidoka-admin-menu-current">{@current_label}</span>
        </span>
        <:end_icon><.icon name="hero-chevron-down" class="size-4" aria-hidden="true" /></:end_icon>
      </UI.Button.button>

      <UI.Navigation.sidebar id="admin-sidebar" label="Admin pages" class="jidoka-admin-sidebar">
        <:header>
          <p class="jidoka-admin-brand">Jidoka Admin</p>
        </:header>
        <:item
          label="Overview"
          navigate={JidokaAdmin.Routes.path(assigns, "/admin")}
          current={@page == :index}
          action={@close_menu}
        >
          <.menu_icon name="hero-home" />
        </:item>
        <:item
          :for={{page, title} <- Contexts.pages()}
          group="Contexts"
          label={title}
          navigate={JidokaAdmin.Routes.path(assigns, "/admin/#{page}")}
          current={@page == page}
          action={@close_menu}
        >
          <.menu_icon name={Map.fetch!(@context_icons, page)} />
        </:item>
        <:item
          :for={{page, title, icon} <- @inspection}
          group="Inspection"
          label={title}
          navigate={JidokaAdmin.Routes.path(assigns, "/admin/#{page}")}
          current={@page == page}
          action={@close_menu}
        >
          <.menu_icon name={icon} />
        </:item>
        <:item
          group="Tools"
          label="Capability catalog"
          navigate={JidokaAdmin.Routes.path(assigns, "/admin/capabilities")}
          current={@page == :capabilities}
          action={@close_menu}
        >
          <.menu_icon name="hero-puzzle-piece" />
        </:item>
        <:item
          group="Tools"
          label="Operator"
          navigate={JidokaAdmin.Routes.path(assigns, "/admin/operator")}
          current={@page == :operator}
          action={@close_menu}
        >
          <.menu_icon name="hero-command-line" />
        </:item>
        <:item
          :if={@studio}
          group="Tools"
          label="Jido Studio"
          href={JidokaAdmin.Routes.path(assigns, "/admin/studio")}
          action={@close_menu}
        >
          <.menu_icon name="hero-rectangle-group" />
        </:item>
      </UI.Navigation.sidebar>

      <main id="admin-page" class="jidoka-admin-page">
        <UI.Feedback.alert
          :if={message = Phoenix.Flash.get(@flash, :info)}
          id="admin-flash-info"
          tone="success"
          urgency="polite"
        >
          {message}
        </UI.Feedback.alert>
        <UI.Feedback.alert
          :if={message = Phoenix.Flash.get(@flash, :error)}
          id="admin-flash-error"
          tone="danger"
          urgency="assertive"
        >
          {message}
        </UI.Feedback.alert>
        {render_slot(@inner_block)}
      </main>
    </UI.Theme.scope>
    """
  end

  defp navigation_label(:index), do: "Overview"
  defp navigation_label(:operator), do: "Operator"
  defp navigation_label(:capabilities), do: "Capability catalog"

  defp navigation_label(page) do
    case List.keyfind(@inspection, page, 0) do
      {^page, title, _icon} -> title
      nil -> Keyword.fetch!(Contexts.pages(), page)
    end
  end

  attr :name, :string, required: true

  defp menu_icon(assigns) do
    ~H"""
    <.icon name={@name} class="jidoka-admin-nav-icon size-4 shrink-0" aria-hidden="true" />
    """
  end
end
