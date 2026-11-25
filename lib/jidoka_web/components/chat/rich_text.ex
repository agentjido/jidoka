defmodule JidokaWeb.Chat.RichText do
  @moduledoc false
  use JidokaWeb, :html

  alias JidokaWeb.Markdown
  alias Phoenix.LiveView.JS

  @code_block ~r/(<pre(?:\s[^>]*)?>.*?<\/pre>)/s

  attr :text, :string, required: true

  def markdown(assigns) do
    assigns = assign(assigns, :fragments, fragments(assigns.text))

    ~H"""
    <div class="chat-markdown">
      <%= for fragment <- @fragments do %>
        <%= case fragment do %>
          <% {:code, html} -> %>
            <div class="chat-code" data-chat-code>
              <div class="chat-code-toolbar">
                <button type="button" phx-click={JS.dispatch("jidoka:copy-code")}>
                  <.icon name="hero-clipboard" class="size-4" /> Copy code
                </button>
                <span role="status"></span>
              </div>
              {html}
            </div>
          <% {:html, html} -> %>
            {html}
        <% end %>
      <% end %>
    </div>
    """
  end

  defp fragments(text) do
    case Markdown.to_html(text, render: [unsafe: false, hardbreaks: true]) do
      {:ok, html} ->
        @code_block
        |> Regex.split(html, include_captures: true, trim: true)
        |> Enum.map(fn
          "<pre" <> _ = block -> {:code, Phoenix.HTML.raw(block)}
          fragment -> {:html, Phoenix.HTML.raw(fragment)}
        end)

      {:error, _reason} ->
        [{:html, Phoenix.HTML.html_escape(text)}]
    end
  end
end
