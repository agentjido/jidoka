defmodule JidokaWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use JidokaWeb, :html

  alias Jidoka.UI

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :jidoka_prefix, :string, default: ""
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  attr :agent_workspace, :boolean,
    default: false,
    doc: "whether to render the focused agent workspace navigation"

  attr :onboarding, :boolean,
    default: false,
    doc: "whether to render the focused onboarding shell"

  attr :authentication, :boolean, default: false, doc: "whether to render the sign-in shell"

  attr :section, :atom,
    default: nil,
    doc: "the selected section in the compact application shell"

  attr :brand_label, :string,
    default: "Jidoka",
    doc: "the label shown beside the brand mark"

  attr :brand_path, :string,
    default: "/chat",
    doc: "the path opened from the brand"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <div
      :if={!@agent_workspace && !@onboarding && !@authentication}
      class={["jidoka-utility-shell", @section == :chat && "jidoka-utility-shell-chat"]}
    >
      <UI.Navigation.sidebar label="Application" class="jidoka-utility-rail">
        <:header>
          <.link
            navigate={JidokaWeb.path(assigns, @brand_path)}
            class="jidoka-brand"
            aria-label={"Open #{@brand_label}"}
          >
            <.brand_mark />
            <strong>{@brand_label}</strong>
          </.link>
        </:header>
        <:item
          :for={{section, label, path, icon} <- utility_sections()}
          label={label}
          navigate={JidokaWeb.path(assigns, path)}
          current={@section == section}
        >
          <span class="jidoka-utility-nav-icon" aria-hidden="true">
            <.icon name={icon} class="size-4" />
          </span>
        </:item>
        <:footer>
          <.profile_menu
            id="utility-profile"
            current_scope={@current_scope}
            jidoka_prefix={@jidoka_prefix}
          />
        </:footer>
      </UI.Navigation.sidebar>

      <main class="jidoka-utility-main">
        <div class="jidoka-utility-content">
          {render_slot(@inner_block)}
        </div>
      </main>
    </div>

    <main :if={@agent_workspace} class="jidoka-workspace-main">
      <div class="jidoka-workspace-content">
        {render_slot(@inner_block)}
      </div>
    </main>

    <main :if={@onboarding} class="jidoka-onboarding-main">
      {render_slot(@inner_block)}
    </main>

    <main :if={@authentication} class="jidoka-auth-page">
      {render_slot(@inner_block)}
    </main>

    <.flash_group flash={@flash} />
    """
  end

  attr :class, :string, default: nil

  def brand_mark(assigns) do
    ~H"""
    <span class={["jidoka-brand-mark", @class]} aria-hidden="true">
      <svg viewBox="0 0 32 32">
        <path d="M10.2 19.5c-2.8-3.1-1.1-6.1 1.6-8.5 1.9-1.8 3.5-3.8 3.2-6.8 4.2 3.2 5 7.1 2.5 10.4-1.4 1.9-3.8 2.9-4.8 5.4-.6 1.6-.3 3.1.6 4.4-2.1-1.2-3.1-2.8-3.1-4.9Z" />
        <path d="M17 23.8c-1.2-2.4-.1-4.4 1.7-6.1 1.7-1.6 2.6-3.2 2.5-5.2 3.4 3.2 3.9 6.4 1.9 9-1.4 1.8-3.6 2.7-4.5 5.1-.8-.8-1.3-1.7-1.6-2.8Z" />
      </svg>
    </span>
    """
  end

  attr :jidoka_prefix, :string, default: ""
  attr :id, :string, default: "agent-profile"
  attr :current_scope, :map, default: nil

  def profile_menu(assigns) do
    assigns = assign(assigns, :profile_name, profile_name(assigns.current_scope))

    ~H"""
    <UI.Navigation.popover
      id={@id}
      title={@profile_name}
      align="start"
      class="jidoka-profile"
      trigger_class="jidoka-profile-trigger"
      trigger_attrs={%{"aria-label" => "Profile for #{@profile_name}"}}
    >
      <:trigger>
        <span class="jidoka-profile-avatar" aria-hidden="true">{String.first(@profile_name)}</span>
        <strong>{@profile_name}</strong>
        <.icon name="hero-chevron-up-down" class="jidoka-profile-chevron size-3" />
      </:trigger>
      <nav class="jidoka-profile-menu" aria-label="Profile">
        <UI.Navigation.link variant="nav" navigate={JidokaWeb.path(assigns, ~p"/settings")}>
          Settings
        </UI.Navigation.link>
        <UI.Navigation.link
          :if={is_nil(Map.get(@current_scope || %{}, :binding_id))}
          variant="nav"
          href={JidokaWeb.path(assigns, Link.authentication(:sign_out_path))}
        >
          Sign out
        </UI.Navigation.link>
      </nav>
      <div class="jidoka-profile-option">
        <span>Appearance</span>
        <.theme_toggle id={"#{@id}-theme"} />
      </div>
    </UI.Navigation.popover>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} class="jidoka-flash-group" aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Renders the color mode switch.

  The head script in `root.html.heex` applies the saved mode before the page
  loads, selects it in each switch, and saves each change.
  """
  attr :id, :string, default: "theme-mode"

  def theme_toggle(assigns) do
    ~H"""
    <UI.Theme.mode_switch id={@id} name={"#{@id}-value"} class="jidoka-theme-toggle" />
    """
  end

  defp utility_sections do
    [
      {:chat, "Chat", ~p"/chat", "hero-chat-bubble-left-right"},
      {:agents, "Agents", ~p"/agents", "hero-cpu-chip"},
      {:settings, "Settings", ~p"/settings", "hero-cog-6-tooth"},
      {:actions, "Actions", ~p"/actions", "hero-bolt"},
      {:system, "System", ~p"/system", "hero-server-stack"}
    ]
  end

  defp profile_name(%{user: %{email: email}}) do
    email
    |> to_string()
    |> String.split("@", parts: 2)
    |> List.first()
    |> String.replace([".", "_", "-"], " ")
    |> String.split()
    |> Enum.map_join(" ", &String.capitalize/1)
    |> case do
      "" -> "Local operator"
      name -> name
    end
  end

  defp profile_name(_scope), do: "Local operator"
end
