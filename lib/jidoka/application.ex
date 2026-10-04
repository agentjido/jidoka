defmodule Jidoka.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      JidokaWeb.Telemetry,
      Jidoka.Repo,
      {DNSCluster, query: Application.get_env(:jidoka, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Jidoka.PubSub},
      Jidoka.Jido,
      Supervisor.child_spec(
        {Jido.AgentServer,
         jido: Jidoka.Jido,
         agent: Jidoka.Topology.Director,
         id: Jidoka.Topology.Director.ref().id,
         restart: :transient},
        id: Jidoka.Topology.Director
      ),
      {Jido.Topology.Controller,
       jido: Jidoka.Jido,
       topology: Jidoka.Topology.instance(),
       lifecycle: Jidoka.Topology.Director.ref(),
       repair: :manual},
      # Start to serve requests, typically the last entry
      JidokaWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :rest_for_one, name: Jidoka.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    JidokaWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
