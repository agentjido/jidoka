defmodule Jidoka.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        JidokaWeb.Telemetry,
        Jidoka.Repo,
        {DNSCluster, query: Application.get_env(:jidoka, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Jidoka.PubSub},
        Jidoka.Jido,
        {Jidoka.Topology,
         jido: Jidoka.Jido, id: Jidoka.Topology.topology().name, activation: :lazy}
      ] ++ load_agent_children() ++ [JidokaWeb.Endpoint]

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

  defp load_agents do
    if Application.get_env(:jidoka, :load_seeds, true) do
      :ok = Jidoka.Seeds.load()
    end

    :ok = Jidoka.Agents.load()
  end

  defp load_agent_children do
    if Application.get_env(:jidoka, :load_agents, true),
      do: [{Task, fn -> load_agents() end}],
      else: []
  end
end
