defmodule JidokaTest.LinkWebSocketFixture do
  @moduledoc "Starts a loopback listener for the public Link WebSocket endpoint."

  use Boundary, top_level?: true, deps: [JidokaWeb], check: [aliases: true]

  def start!(%{} = context), do: [context] |> start!() |> hd()

  def start!([_ | _] = contexts) do
    clients = Enum.map(contexts, &client/1)
    previous = Application.fetch_env!(:jidoka, :link_clients)
    ExUnit.Callbacks.on_exit(fn -> Application.put_env(:jidoka, :link_clients, previous) end)
    Application.put_env(:jidoka, :link_clients, clients)

    url = listen!()
    for client <- clients, do: {:websocket, url, client["token"]}
  end

  def start!(token) when is_binary(token), do: {:websocket, listen!(), token}

  defp client(%{principal: {:agent, id}, grants: grants}) do
    %{
      "id" => id,
      "token" => Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false),
      "grants" => Enum.group_by(grants, &elem(&1, 0), &elem(&1, 1))
    }
  end

  defp listen! do
    listener =
      ExUnit.Callbacks.start_supervised!(
        {Bandit, plug: JidokaWeb.Endpoint, ip: {127, 0, 0, 1}, port: 0, startup_log: false}
      )

    {:ok, {{127, 0, 0, 1}, port}} = ThousandIsland.listener_info(listener)
    "ws://127.0.0.1:#{port}/link/websocket"
  end
end
