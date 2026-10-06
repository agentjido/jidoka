defmodule Jidoka.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    :ok = Jidoka.Data.Target.validate_runtime_target()

    children = children()

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :rest_for_one, name: Jidoka.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @doc false
  def children do
    [JidokaWeb.Telemetry] ++
      data_lock_children() ++
      [
        Jidoka.Data.repo(),
        {DNSCluster, query: Application.get_env(:jidoka, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Jidoka.PubSub},
        Jidoka.Jido,
        {Jidoka.Topology,
         jido: Jidoka.Jido, id: Jidoka.Topology.topology().name, activation: :lazy},
        {Jidoka.Agents.Startup, startup_options()},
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
      load_agents: Application.get_env(:jidoka, :load_agents, true)
    ]
  end

  defp data_lock_children do
    case Application.fetch_env!(:jidoka, :storage).target do
      :desktop -> [Jidoka.Data.DesktopLock]
      :server -> []
    end
  end
end
