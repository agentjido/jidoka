defmodule JidokaAdmin.Auth do
  @moduledoc """
  Connects Admin to the host's authorization. The adapter must check
  the current authorization in both callbacks. Store an opaque host
  session reference in the map returned by `session/1`.
  """

  import Phoenix.Component, only: [assign: 3]

  @callback authorize(Plug.Conn.t()) :: Plug.Conn.t()
  @callback session(Plug.Conn.t()) :: map()
  @callback authorized?(map()) :: boolean()

  @check_after 5_000

  def init(adapter), do: adapter

  def call(conn, :standalone_development), do: conn
  def call(conn, adapter), do: adapter.authorize(conn)

  @doc false
  def session(conn, adapter) do
    script = Enum.map_join(conn.script_name, "", &("/" <> &1))

    %{
      "admin_prefix" => script <> conn.private.jidoka_mount,
      "admin_studio" => conn.private.jidoka_admin_studio,
      "admin_host" => if(adapter == :standalone_development, do: %{}, else: adapter.session(conn))
    }
  end

  @doc false
  def on_mount(adapter, _params, session, socket) do
    socket =
      socket
      |> assign(:admin_prefix, session["admin_prefix"])
      |> assign(:admin_studio, session["admin_studio"])

    host = session["admin_host"]
    socket = assign(socket, :admin_access, {adapter, host})

    cond do
      adapter == :standalone_development ->
        {:cont, socket}

      not (is_map(host) and adapter.authorized?(host)) ->
        disconnect(socket)

      not Phoenix.LiveView.connected?(socket) ->
        {:cont, socket}

      true ->
        check_later()

        {:cont,
         socket
         |> Phoenix.LiveView.attach_hook(:admin_auth, :handle_event, fn _, _, socket ->
           check(adapter, host, socket)
         end)
         |> Phoenix.LiveView.attach_hook(:admin_auth, :handle_params, fn _, _, socket ->
           check(adapter, host, socket)
         end)
         |> Phoenix.LiveView.attach_hook(:admin_auth, :handle_info, fn
           :jidoka_admin_check_access, socket ->
             case check(adapter, host, socket) do
               {:cont, socket} ->
                 check_later()
                 {:halt, socket}

               {:halt, socket} ->
                 {:halt, socket}
             end

           _message, socket ->
             check(adapter, host, socket)
         end)}
    end
  end

  @doc false
  def current?(:standalone), do: true
  def current?({:standalone_development, _host}), do: true
  def current?({adapter, host}) when is_map(host), do: adapter.authorized?(host)
  def current?(_invalid), do: false

  defp check_later, do: Process.send_after(self(), :jidoka_admin_check_access, @check_after)

  defp check(adapter, host, socket) do
    if adapter.authorized?(host), do: {:cont, socket}, else: disconnect(socket)
  end

  defp disconnect(socket), do: {:halt, Phoenix.LiveView.redirect(socket, to: "/")}
end
