defmodule JidokaWeb.Chat.Evidence do
  @moduledoc false
  use JidokaWeb, :html

  alias JidokaWeb.Chat.Activity

  attr :id, :string, required: true
  attr :src, :string, required: true
  attr :alt, :string, required: true
  attr :caption, :string, required: true

  def image(assigns) do
    ~H"""
    <figure id={@id} class="chat-inline-image">
      <img src={@src} alt={@alt} width="640" height="280" />
      <figcaption>{@caption}</figcaption>
    </figure>
    """
  end

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :description, :string, required: true
  attr :image_src, :string, default: nil
  slot :inner_block, required: true

  def attachment(assigns) do
    ~H"""
    <details id={@id} class="chat-attachment">
      <summary>
        <img :if={@image_src} src={@image_src} alt="" />
        <span :if={!@image_src} class="chat-evidence-icon" aria-hidden="true">
          <.icon name="hero-document-text" class="size-5" />
        </span>
        <span><strong>{@name}</strong><small>{@description}</small></span>
      </summary>
      <div class="chat-attachment-preview">{render_slot(@inner_block)}</div>
    </details>
    """
  end

  attr :id, :string, required: true
  attr :url, :string, required: true
  attr :domain, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true

  def unfurl(assigns) do
    ~H"""
    <.link id={@id} href={@url} class="chat-unfurl" rel="noreferrer">
      <span><small>{@domain}</small><strong>{@title}</strong><span>{@description}</span></span>
      <.icon name="hero-arrow-up-right" class="size-5" />
    </.link>
    """
  end

  attr :id, :string, required: true
  attr :sources, :list, required: true

  def sources(assigns) do
    ~H"""
    <Activity.disclosure id={@id} icon="hero-link" title={"#{length(@sources)} sources"} open>
      <ol class="chat-sources">
        <li :for={source <- @sources}>
          <.link href={source.href}>
            <span><strong>{source.title}</strong><small>{source.label}</small></span>
            <span>{source.kind}</span>
          </.link>
        </li>
      </ol>
    </Activity.disclosure>
    """
  end
end
