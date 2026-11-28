defmodule JidokaWeb.StaticAssets do
  @moduledoc false

  import Plug.Conn

  @doc "Prepares the static asset plug options."
  def init(directory) do
    Plug.Static.init(at: "/", from: {:jidoka, "priv/static/" <> directory}, gzip: true)
  end

  @doc "Serves a packaged static asset when its path matches."
  def call(conn, opts) do
    case Plug.Static.call(conn, opts) do
      %{halted: true} = conn -> conn
      conn -> send_resp(conn, 404, "") |> halt()
    end
  end
end
