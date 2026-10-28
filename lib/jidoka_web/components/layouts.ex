defmodule JidokaWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use JidokaWeb, :html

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
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  attr :agent_workspace, :boolean,
    default: false,
    doc: "whether to render the focused agent workspace navigation"

  attr :actors_collapsed, :boolean,
    default: false,
    doc: "whether the agent library is collapsed"

  attr :onboarding, :boolean,
    default: false,
    doc: "whether to render the focused onboarding shell"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <header
      :if={@agent_workspace}
      id="agent-workspace-nav"
      class="jidoka-workspace-nav"
    >
      <.link navigate={~p"/actors"} class="jidoka-workspace-brand" aria-label="Jidoka agents">
        <span class="jidoka-workspace-mark">J</span>
        <span class="jidoka-workspace-name">JIDOKA</span>
      </.link>
      <button
        id="toggle-agent-workspace"
        type="button"
        phx-click="toggle-actor-library"
        class="jidoka-workspace-agents"
        aria-expanded={to_string(!@actors_collapsed)}
        aria-label="Toggle agents"
      >
        <.icon name="hero-bars-3" class="size-4" />
        <span class="jidoka-workspace-label">Agents</span>
      </button>
      <.link
        id="new-actor"
        patch={~p"/actors/new"}
        class="jidoka-workspace-new-agent"
        aria-label="New agent"
      >
        <.icon name="hero-plus" class="size-5" />
        <span class="jidoka-workspace-label">New agent</span>
      </.link>
    </header>

    <header
      :if={!@agent_workspace && !@onboarding}
      class="navbar border-b border-base-300 bg-base-100 px-4 sm:px-6 lg:px-8"
    >
      <div class="mx-auto flex w-full max-w-screen-2xl items-center justify-between">
        <.link navigate={~p"/actors"} class="btn btn-ghost h-auto gap-3 px-2">
          <span class="avatar avatar-placeholder">
            <span class="w-9 rounded-box bg-neutral text-neutral-content">
              <span class="text-sm font-bold">J</span>
            </span>
          </span>
          <span>
            <span class="block text-left text-sm font-semibold">Jidoka</span>
            <span class="block text-left text-xs font-normal uppercase opacity-50">
              Agent control plane
            </span>
          </span>
        </.link>
        <ul class="menu menu-horizontal items-center gap-1 p-0">
          <li>
            <.link navigate={~p"/actors"} class="btn btn-ghost btn-sm">Actors</.link>
          </li>
          <li>
            <.link navigate={~p"/actions"} class="btn btn-ghost btn-sm">Actions</.link>
          </li>
          <li>
            <.link navigate={~p"/system"} class="btn btn-ghost btn-sm">System</.link>
          </li>
          <li>
            <.link navigate={~p"/settings"} class="btn btn-ghost btn-sm">Settings</.link>
          </li>
          <li :if={@current_scope}>
            <.link href={Jidoka.Authentication.sign_out_path()} class="btn btn-ghost btn-sm">
              Sign out
            </.link>
          </li>
          <li>
            <.theme_toggle />
          </li>
        </ul>
      </div>
    </header>

    <main class={[
      @agent_workspace && "jidoka-workspace-main",
      !@agent_workspace && !@onboarding && "px-4 py-6 sm:px-6 lg:px-8",
      @onboarding && "min-h-screen bg-base-200 px-4 py-8 sm:px-6 sm:py-12"
    ]}>
      <div class={
        cond do
          @agent_workspace -> "jidoka-workspace-content"
          @onboarding -> "mx-auto max-w-3xl"
          true -> "mx-auto max-w-screen-2xl space-y-4"
        end
      }>
        {render_slot(@inner_block)}
      </div>
    </main>

    <.flash_group flash={@flash} />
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
    <div id={@id} aria-live="polite">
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
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 [[data-theme-source=system]_&]:!left-0 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
