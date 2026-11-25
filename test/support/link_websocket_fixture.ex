defmodule JidokaTest.LinkWebSocketFixture do
  @moduledoc "Starts a loopback listener for the public Link WebSocket endpoint."

  use Boundary, top_level?: true, deps: [JidokaWeb], check: [aliases: true]

  def start!(%{principal: {:agent, id}, grants: grants}) do
    token = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
    previous = Application.fetch_env!(:jidoka, :link_clients)
    ExUnit.Callbacks.on_exit(fn -> Application.put_env(:jidoka, :link_clients, previous) end)

    Application.put_env(:jidoka, :link_clients, [
      %{
        "id" => id,
        "token" => token,
        "grants" => Enum.group_by(grants, &elem(&1, 0), &elem(&1, 1))
      }
    ])

    start!(token)
  end

  def start!(token) when is_binary(token) do
    listener =
      ExUnit.Callbacks.start_supervised!(
        {Bandit, plug: JidokaWeb.Endpoint, ip: {127, 0, 0, 1}, port: 0, startup_log: false}
      )

    {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(listener)
    {:websocket, "ws://127.0.0.1:#{port}/link/websocket", token}
  end
end
