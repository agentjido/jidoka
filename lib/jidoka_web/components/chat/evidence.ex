defmodule JidokaWeb.Chat.Evidence do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI

  attr :id, :string, required: true
  attr :src, :string, required: true
  attr :alt, :string, required: true
  attr :caption, :string, required: true

  def image(assigns) do
    ~H"""
    <figure id={@id} class="jidoka-chat-figure">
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
    <UI.Navigation.disclosure id={@id} class="jidoka-chat-attachment">
      <:summary>
        <span class="jidoka-chat-preview" data-kind={if(@image_src, do: "image", else: "file")}>
          <span class="jidoka-chat-preview__item">
            <img :if={@image_src} src={@image_src} alt="" />
            <span :if={!@image_src} class="jidoka-chat-preview__mark" aria-hidden="true">▤</span>
            <span><strong>{@name}</strong><small>{@description}</small></span>
          </span>
        </span>
      </:summary>
      <div data-attachment-preview>{render_slot(@inner_block)}</div>
    </UI.Navigation.disclosure>
    """
  end

  attr :id, :string, required: true
  attr :url, :string, required: true
  attr :domain, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true

  def unfurl(assigns) do
    ~H"""
    <UI.Chat.preview_card
      id={@id}
      kind="link"
      href={@url}
      title={@title}
      detail={"#{@domain} · #{@description}"}
    />
    """
  end

  attr :id, :string, required: true
  attr :sources, :list, required: true

  def sources(assigns) do
    ~H"""
    <UI.Chat.disclosure id={@id} kind="sources" title={"#{length(@sources)} sources"} open>
      <ol class="jidoka-chat-sources">
        <li :for={source <- @sources}>
          <UI.Content.citation href={source.href}>{source.title}</UI.Content.citation>
          <small>{source.label} · {source.kind}</small>
        </li>
      </ol>
    </UI.Chat.disclosure>
    """
  end
end
