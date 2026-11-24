defmodule JidokaWeb.ChatPreviewLive do
  @moduledoc false
  use JidokaWeb, :live_view

  alias JidokaWeb.Chat.{Activity, Composer, Evidence, Message, Request, RichText, Room, Thread}
  alias JidokaWeb.ChatPreviewLive.Fixtures

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Chat components",
       members: Fixtures.members(),
       analysis: Fixtures.analysis(),
       sources: Fixtures.sources(),
       search_form: to_form(%{"terms" => "schema"}, as: :search, id: "preview-search-input"),
       composer: demo_form("preview-room", "@op Check the replay results."),
       thread_composer: demo_form("preview-thread", ""),
       waiting_composer: demo_form("preview-waiting", "")
     )}
  end

  defp demo_form(id, text),
    do: to_form(%{"text" => text, "retry" => id}, as: :post, id: id)
end
