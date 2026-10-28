defmodule Jidoka.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    :ok = Jidoka.Storage.validate_runtime_target()

    children = children()

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :rest_for_one, name: Jidoka.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @doc false
  def children do
    [
      JidokaWeb.Telemetry,
      Jidoka.Credentials.Vault,
      Jidoka.Storage.repo(),
      {AshAuthentication.Supervisor, otp_app: :jidoka},
      {DNSCluster, query: Application.get_env(:jidoka, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Jidoka.PubSub},
      {Task.Supervisor, name: Jidoka.RuntimeTaskSupervisor},
      Jidoka.Library,
      Jidoka.Jido,
      {Arbor.MCP.Server.Runtime,
       name: Jidoka.MCP.Runtime,
       handler: JidokaWeb.MCPHandler,
       handler_args: [],
       transport: :mounted_http,
       protocol_mode: :prefer_modern,
       server_info: %{name: "jidoka", version: "0.1.0"},
       request_timeout_ms: 10_000},
      {Jidoka.Startup, startup_options()},
      JidokaWeb.Endpoint
    ]
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    JidokaWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp startup_options do
    [
      load_seeds: Application.get_env(:jidoka, :load_seeds, true),
      reconcile_runtime: Application.get_env(:jidoka, :reconcile_runtime, true)
    ]
  end
end
