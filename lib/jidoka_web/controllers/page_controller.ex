defmodule JidokaWeb.PageController do
  use JidokaWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
