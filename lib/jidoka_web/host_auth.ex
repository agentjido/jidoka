defmodule JidokaWeb.HostAuth do
  @moduledoc "Connects a Phoenix host's browser session to the bound Jidoka owner."

  @behaviour Plug

  import Plug.Conn
  import Phoenix.Component, only: [assign: 2]

  alias JidokaLink, as: Link

  @type identity :: {:ok, namespace :: String.t(), account_id :: String.t()} | :error
  @callback from_conn(Plug.Conn.t()) :: identity()
  @callback session(Plug.Conn.t()) :: map()
  @callback from_session(map()) :: identity()

  @impl true
  def init(adapter), do: adapter

  @impl true
  def call(conn, adapter) do
    case resolve(adapter.from_conn(conn)) do
      {:ok, owner, binding_id} ->
        conn |> assign(:jidoka_user, owner) |> assign(:jidoka_binding_id, binding_id)

      {:error, _reason} ->
        conn |> send_resp(403, "Jidoka access is required.") |> halt()
    end
  end

  def on_mount(adapter, _params, session, socket) do
    case resolve(adapter.from_session(session["jidoka_host_session"] || %{})) do
      {:ok, owner, binding_id} ->
        if Phoenix.LiveView.connected?(socket), do: Link.watch_host_binding(binding_id)

        socket =
          socket
          |> assign(
            jidoka_host_adapter: adapter,
            jidoka_host_session: session["jidoka_host_session"],
            jidoka_user: owner,
            jidoka_binding_id: binding_id,
            jidoka_prefix: session["jidoka_prefix"] || ""
          )
          |> Phoenix.LiveView.attach_hook(:jidoka_host_access, :handle_event, &authorize_event/3)
          |> Phoenix.LiveView.attach_hook(:jidoka_host_access, :handle_info, &handle_info/2)

        {:cont, socket}

      {:error, _reason} ->
        {:halt, Phoenix.LiveView.redirect(socket, to: session["jidoka_prefix"] || "/")}
    end
  end

  @doc false
  def live_owner?(%{
        jidoka_host_adapter: adapter,
        jidoka_host_session: session,
        jidoka_binding_id: id
      }) do
    match?({:ok, _owner, ^id}, resolve(adapter.from_session(session)))
  end

  def live_owner?(_assigns), do: false

  defp authorize_event(_event, _params, socket) do
    if live_owner?(socket.assigns), do: {:cont, socket}, else: disconnect(socket)
  end

  defp handle_info(:link_credential_revoked, socket), do: disconnect(socket)
  defp handle_info(_message, socket), do: {:cont, socket}

  defp disconnect(socket) do
    {:halt, Phoenix.LiveView.redirect(socket, to: JidokaWeb.path(socket, "/"))}
  end

  defp resolve({:ok, namespace, subject}) when is_binary(namespace) and is_binary(subject),
    do: Link.authentication({:host_owner, namespace, subject})

  defp resolve(_identity), do: {:error, :unauthorized}
end
