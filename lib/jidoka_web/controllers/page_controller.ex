defmodule JidokaWeb.PageController do
  use JidokaWeb, :controller

  def home(conn, _params) do
    redirect(conn, to: ~p"/actors")
  end
end
