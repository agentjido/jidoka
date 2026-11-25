defmodule JidokaWeb.PageController do
  use JidokaWeb, :controller

  def legacy_onboarding(conn, _params), do: redirect(conn, to: JidokaWeb.path(conn, ~p"/"))
end
