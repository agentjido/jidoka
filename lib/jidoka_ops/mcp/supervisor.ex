defmodule JidokaOps.MCP.Supervisor do
  @moduledoc false

  use Supervisor

  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl Supervisor
  def init(_opts) do
    children = [
      {Arbor.MCP.Server.Runtime,
       name: JidokaOps.MCP.Runtime,
       handler: JidokaOps.MCP.Handler,
       handler_args: [],
       transport: :mounted_http,
       protocol_mode: :prefer_modern,
       server_info: %{name: "jidoka", version: "0.1.0"},
       request_timeout_ms: 10_000}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
