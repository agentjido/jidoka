defmodule JidokaOps.MCP.Plug.BearerAuth do
  @moduledoc "Authenticates the bearer token for the MCP HTTP endpoint."

  @behaviour Plug

  import Plug.Conn

  alias Jidoka.Accounts.Scope
  @realm "jidoka-mcp"

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, _opts) do
    with {:ok, token} <- bearer_token(conn),
         {:ok, %Scope{} = scope} <- JidokaOps.MCP.authenticate(token) do
      auth_info = %Arbor.MCP.Server.AuthInfo{
        subject: scope.user.id,
        scopes: [JidokaOps.MCP.token_scope()],
        claims: %{"scope" => JidokaOps.MCP.token_scope(), "sub" => scope.user.id}
      }

      conn
      |> assign(:current_user, scope.user)
      |> assign(:current_scope, scope)
      |> Ash.PlugHelpers.set_actor(scope.user)
      |> Arbor.MCP.HttpPlug.put_auth_info(auth_info)
    else
      {:error, :setup_required} -> setup_required(conn)
      _error -> unauthorized(conn)
    end
  end

  defp bearer_token(conn) do
    case get_req_header(conn, "authorization") do
      [header] -> parse_bearer_token(header)
      _headers -> {:error, :missing_or_invalid_bearer_token}
    end
  end

  defp parse_bearer_token(header) do
    case String.split(header, " ", parts: 2, trim: true) do
      [scheme, token] ->
        token = String.trim(token)

        if String.downcase(scheme) == "bearer" and token != "" and
             not String.contains?(token, [" ", "\t"]) do
          {:ok, token}
        else
          {:error, :invalid_bearer_token}
        end

      _invalid ->
        {:error, :invalid_bearer_token}
    end
  end

  defp unauthorized(conn) do
    body =
      Jason.encode!(%{
        "error" => %{
          "code" => "unauthorized",
          "message" => "A valid MCP bearer token is required."
        }
      })

    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("www-authenticate", ~s(Bearer realm="#{@realm}"))
    |> put_resp_content_type("application/json")
    |> send_resp(:unauthorized, body)
    |> halt()
  end

  defp setup_required(conn) do
    body =
      Jason.encode!(%{
        "error" => %{
          "code" => "setup_required",
          "message" => "Jidoka setup must be completed before MCP can be used."
        }
      })

    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_content_type("application/json")
    |> send_resp(:service_unavailable, body)
    |> halt()
  end
end
