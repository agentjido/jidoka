defmodule JidokaLink.MCP do
  @moduledoc "Mounts the Link MCP endpoint on the host HTTP server."

  @behaviour Plug

  import Plug.Conn

  alias Arbor.MCP.HttpPlug
  alias Arbor.MCP.Server.Runtime
  alias JidokaLink.MCP.Handler

  @runtime JidokaLink.MCP.Runtime

  def child_spec(_opts) do
    Runtime.child_spec(
      id: __MODULE__,
      name: @runtime,
      transport: :mounted_http,
      handler: Handler
    )
  end

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, context} <- JidokaLink.authentication({:external_context, token, "mcp"}) do
      endpoint = Phoenix.Controller.endpoint_module(conn)

      opts =
        HttpPlug.init(
          path: "/api/mcp",
          runtime: @runtime,
          allowed_hosts: [endpoint.host(), "localhost", "127.0.0.1", "::1"],
          handler_opts: context,
          principal_id: principal_id(context)
        )

      HttpPlug.call(conn, opts)
    else
      _other ->
        conn
        |> put_resp_header("www-authenticate", "Bearer")
        |> send_resp(401, "")
        |> halt()
    end
  end

  defp principal_id(%{credential_id: id}), do: "credential:#{id}"
  defp principal_id(%{principal: {kind, id}}), do: "#{kind}:#{id}"
end
