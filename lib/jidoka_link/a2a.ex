defmodule JidokaLink.A2A do
  @moduledoc "Mounts the text A2A JSON-RPC endpoint on the host HTTP server."

  @behaviour Plug

  import Plug.Conn

  alias JidokaLink.A2A.RPC

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    conn = put_resp_header(conn, "cache-control", "no-store")

    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, context} <- JidokaLink.authentication({:external_context, token, "a2a"}) do
      dispatch(conn, context)
    else
      _other -> unauthorized(conn)
    end
  end

  defp dispatch(
         %{method: "GET", path_info: [agent_id, ".well-known", "agent-card.json"]} = conn,
         context
       ) do
    if MapSet.member?(context.grants, {"chat.start", agent_id}) do
      endpoint = Phoenix.Controller.endpoint_module(conn)
      path = Enum.map_join(conn.script_name, "", &("/" <> &1))
      url = endpoint.url() <> path <> "/" <> URI.encode(agent_id, &URI.char_unreserved?/1)
      respond(conn, 200, RPC.card(agent_id, url))
    else
      send_resp(conn, 404, "")
    end
  end

  defp dispatch(%{method: "POST", path_info: [agent_id], body_params: params} = conn, context) do
    if get_req_header(conn, "a2a-version") in [[], ["1.0"]] do
      reply = RPC.handle(context, agent_id, params)

      if JidokaLink.credential_active?(context),
        do: respond(conn, 200, reply),
        else: unauthorized(conn)
    else
      respond(conn, 200, RPC.unsupported_version(params))
    end
  end

  defp dispatch(conn, _context), do: send_resp(conn, 404, "")

  defp unauthorized(conn),
    do: conn |> put_resp_header("www-authenticate", "Bearer") |> send_resp(401, "")

  defp respond(conn, status, payload) do
    conn |> put_resp_content_type("application/json") |> send_resp(status, JSON.encode!(payload))
  end
end
