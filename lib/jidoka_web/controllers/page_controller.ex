defmodule JidokaWeb.PageController do
  @moduledoc false

  use JidokaWeb, :controller

  @doc "Redirects the legacy onboarding path to the current entry point."
  def legacy_onboarding(conn, _params), do: redirect(conn, to: JidokaWeb.path(conn, ~p"/"))
end
