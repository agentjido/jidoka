defmodule JidokaWeb.Upgrade do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI

  attr :update, :map, default: nil

  def notice(assigns) do
    ~H"""
    <UI.Feedback.alert
      :if={@update}
      id="chat-upgrade-notice"
      tone="info"
      urgency="polite"
      class="jidoka-upgrade-notice"
    >
      Jidoka {@update.version} is available
      <:actions>
        <UI.Navigation.link href={@update.url} target="_blank" rel="noopener noreferrer">
          View release
        </UI.Navigation.link>
      </:actions>
    </UI.Feedback.alert>
    """
  end
end
