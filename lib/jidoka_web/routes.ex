defmodule JidokaWeb.Routes do
  @moduledoc "Mounts Jidoka in a Phoenix router using the host's LiveView socket."

  @behaviour Plug

  alias JidokaLink.BrowserAuth

  require JidokaWeb.RouteDefinitions

  @doc "Adds the Jidoka surfaces to an existing Phoenix router."
  defmacro jidoka_routes(path, opts \\ []) do
    quote do
      require JidokaWeb.RouteDefinitions
      JidokaWeb.RouteDefinitions.jidoka_routes(unquote(path), unquote(opts))
    end
  end

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, :capture_mount), do: Plug.Conn.put_private(conn, :jidoka_prefix, prefix(conn))

  @doc false
  def live_session_opts(hook, auth \\ nil) do
    JidokaWeb.RouteDefinitions.live_session_opts(hook, auth)
  end

  @doc false
  def session(conn, nil) do
    Map.put(BrowserAuth.session(conn), "jidoka_prefix", prefix(conn))
  end

  def session(conn, adapter) do
    %{"jidoka_host_session" => adapter.session(conn), "jidoka_prefix" => prefix(conn)}
  end

  @doc false
  def sign_out_session(conn) do
    Map.put(session(conn, nil), "sign_out_path", path(conn, BrowserAuth.route_paths().sign_out))
  end

  @doc false
  defdelegate prefix(context), to: JidokaWeb.Mount

  @doc false
  def path(path), do: path

  @doc false
  defdelegate path(context, path), to: JidokaWeb.Mount

  @doc false
  def socket_path(conn) do
    script = Enum.map_join(conn.script_name, "", &("/" <> &1))
    script <> (conn.private[:jidoka_socket_path] || "/live")
  end

  @doc false
  def mount_path_info(conn) do
    mount = String.split(conn.private[:jidoka_mount] || "", "/", trim: true)
    Enum.drop(conn.path_info, length(mount))
  end

  @doc false
  def static_path(path), do: path

  @doc false
  def asset_path(conn, "/" <> path = original) do
    if conn.private[:jidoka_standalone] != false do
      JidokaWeb.Endpoint.static_path(original)
    else
      manifest = Application.app_dir(:jidoka, "priv/static/cache_manifest.json")

      asset =
        with {:ok, content} <- File.read(manifest),
             {:ok, %{"latest" => latest}} <- JSON.decode(content) do
          Map.get(latest, path, path)
        else
          _ -> path
        end

      path(conn, "/" <> asset)
    end
  end
end
