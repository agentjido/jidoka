defmodule JidokaWeb.Chat.RichText do
  @moduledoc false
  use JidokaWeb, :html

  alias JidokaWeb.Markdown
  alias Phoenix.LiveView.JS

  @code_block ~r/(<pre(?:\s[^>]*)?>.*?<\/pre>)/s
  @card_fence "```jidoka-card"

  # Keep the card markup out of the preview, even when a chunk ends inside the opening line.
  def streaming_text(text) do
    {lines, rest} =
      Enum.split_while(String.split(text, "\n"), &(String.trim_trailing(&1) != @card_fence))

    if rest == [] and String.starts_with?(@card_fence, List.last(lines)) do
      lines |> Enum.drop(-1) |> Enum.join("\n")
    else
      Enum.join(lines, "\n")
    end
  end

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
