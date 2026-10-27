defmodule JidokaWeb.ActorWorkbenchLive.Components do
  @moduledoc false

  use JidokaWeb, :html

  @themes [light: "github_light", dark: "github_dark"]
  @syntax_highlight [
    engine: :lumis,
    opts: [
      formatter: {:html_multi_themes, themes: @themes, default_theme: "light-dark()"}
    ]
  ]

  attr :status, :atom, required: true

  def status_badge(assigns) do
    ~H"""
    <span class={["badge badge-sm capitalize", status_badge_class(@status)]}>
      {@status}
    </span>
    """
  end

  attr :status, :atom, required: true

  def status_dot(assigns) do
    ~H"""
    <span class={["status status-sm", status_dot_class(@status)]} aria-label={@status}></span>
    """
  end

  attr :source, :string, required: true, values: ~w(stored derived runtime ui)

  def source_badge(assigns) do
    ~H"""
    <span class={["badge badge-sm uppercase", source_badge_class(@source)]}>
      {@source}
    </span>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :source, :string, required: true, values: ~w(stored derived runtime)
  attr :json, :string, required: true

  def json_panel(assigns) do
    assigns = assign(assigns, :highlighted_json, highlight_json(assigns.json))

    ~H"""
    <section id={@id} class="space-y-3">
      <header class="flex items-start justify-between gap-4">
        <div>
          <h3 class="font-semibold">{@title}</h3>
          <p class="text-sm text-base-content/60">{@description}</p>
        </div>
        <.source_badge source={@source} />
      </header>
      <div class="overflow-hidden rounded-box bg-base-200 text-base-content">
        <div class="flex gap-2 px-5 pb-4 pt-5" aria-hidden="true">
          <span class="size-3 rounded-full bg-base-content/30"></span>
          <span class="size-3 rounded-full bg-base-content/30"></span>
          <span class="size-3 rounded-full bg-base-content/30"></span>
        </div>
        <pre class="overflow-x-auto px-5 pb-5 text-sm"><code translate="no" tabindex="0">{@highlighted_json}</code></pre>
      </div>
    </section>
    """
  end

  attr :content, :string, required: true
  attr :bare, :boolean, default: false

  def markdown(assigns) do
    assigns = assign(assigns, :html, render_markdown(assigns.content))

    ~H"""
    <div :if={@bare} class="jidoka-markdown">
      {@html}
    </div>
    <div :if={!@bare} class="chat chat-start w-full">
      <div class="chat-header mb-1 text-xs opacity-60">Actor response</div>
      <div class="chat-bubble chat-bubble-success max-w-full overflow-x-auto">
        {@html}
      </div>
    </div>
    """
  end

  attr :id, :string, default: nil
  attr :icon, :string, default: "hero-information-circle"
  slot :inner_block, required: true

  def empty_state(assigns) do
    ~H"""
    <div
      id={@id}
      class="alert alert-vertical border border-dashed border-base-300 bg-base-200/50 py-8 text-center"
    >
      <.icon name={@icon} class="size-6 opacity-40" />
      <div class="text-sm text-base-content/60">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  defp status_badge_class(:running), do: "badge-success"
  defp status_badge_class(:pending), do: "badge-warning"
  defp status_badge_class(:unavailable), do: "badge-error"
  defp status_badge_class(_status), do: "badge-ghost"

  defp status_dot_class(:running), do: "status-success"
  defp status_dot_class(:pending), do: "status-warning"
  defp status_dot_class(:unavailable), do: "status-error"
  defp status_dot_class(_status), do: "status-neutral"

  defp source_badge_class("stored"), do: "badge-secondary"
  defp source_badge_class("derived"), do: "badge-info"
  defp source_badge_class("runtime"), do: "badge-success"
  defp source_badge_class("ui"), do: "badge-neutral"

  defp highlight_json(json) do
    options =
      {:html_multi_themes,
       language: "json", structure: :inline, themes: @themes, default_theme: "light-dark()"}

    case Lumis.highlight(json, formatter: options) do
      {:ok, html} -> Phoenix.HTML.raw(html)
      {:error, _reason} -> Phoenix.HTML.html_escape(json)
    end
  end

  defp render_markdown(markdown) do
    options = [
      extension: [strikethrough: true, table: true, tasklist: true],
      syntax_highlight: @syntax_highlight
    ]

    case MDEx.to_html(markdown, options) do
      {:ok, html} -> Phoenix.HTML.raw(html)
      {:error, _reason} -> Phoenix.HTML.html_escape(markdown)
    end
  end
end
