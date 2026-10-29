defmodule JidokaWeb.PageController do
  use JidokaWeb, :controller

  def home(conn, _params) do
    path =
      case Jidoka.Onboarding.access(:protected, conn.assigns[:current_user]) do
        :allow -> ~p"/actors"
        {:deny, _reason} -> ~p"/onboarding"
      end

    redirect(conn, to: path)
  end
end
