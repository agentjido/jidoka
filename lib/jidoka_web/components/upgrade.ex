defmodule JidokaWeb.Upgrade do
  @moduledoc false
  use JidokaWeb, :html

  attr :update, :map, default: nil

  def notice(assigns) do
    ~H"""
    <div
      :if={@update}
      id="chat-upgrade-notice"
      role="status"
      class="flex flex-wrap items-center gap-x-3 gap-y-1 border-b border-current/10 px-4 py-2 text-sm"
    >
      <span class="font-medium">Jidoka {@update.version} is available</span>
      <.link
        href={@update.url}
        target="_blank"
        rel="noopener noreferrer"
        class="underline underline-offset-2"
      >
        View release
      </.link>
    </div>
    """
  end
end
