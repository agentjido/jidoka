defmodule JidokaWeb.LinkUpgrade do
  @moduledoc false

  import Plug.Conn
  alias JidokaWeb.LinkSocket
  alias Phoenix.Socket.Transport
  alias Plug.Conn.Utils

  @token_prefix "base64url.bearer.phx."
  @options [check_origin: true, max_frame_size: 1_048_576, timeout: 60_000]

  @doc "Returns the action for the Link upgrade plug."
  def init(action), do: action

  @doc "Checks the request and upgrades an authorized Link WebSocket."
  def call(conn, :upgrade) do
    endpoint = Phoenix.Controller.endpoint_module(conn)
    conn = Transport.check_origin(conn, LinkSocket, endpoint, @options)

    if conn.halted do
      conn
    else
      upgrade(conn)
    end
  end

  defp upgrade(conn) do
    with [header | _] <- get_req_header(conn, "sec-websocket-protocol"),
         protocols <- Utils.list(header),
         true <- "phoenix" in protocols,
         [@token_prefix <> encoded] <-
           Enum.filter(protocols, &String.starts_with?(&1, @token_prefix)),
         {:ok, token} <- Base.url_decode64(encoded, padding: false),
         {:ok, context} <- LinkSocket.connect(%{connect_info: %{auth_token: token}}) do
      conn
      |> put_resp_header("sec-websocket-protocol", "phoenix")
      |> WebSockAdapter.upgrade(LinkSocket, context, @options)
      |> halt()
    else
      _ -> send_resp(conn, 403, "") |> halt()
    end
  rescue
    error in WebSockAdapter.UpgradeError -> send_resp(conn, 400, error.message) |> halt()
  end
end
