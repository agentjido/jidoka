defmodule Jidoka.Application do
  use Boundary,
    top_level?: true,
    deps: [Jidoka, JidokaOps, JidokaWeb]

  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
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
      Jidoka.Vault,
      Jidoka.Storage.repo(),
      {AshAuthentication.Supervisor, otp_app: :jidoka},
      {DNSCluster, query: Application.get_env(:jidoka, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Jidoka.PubSub},
      Jidoka.Capabilities.action_test_supervisor_child_spec(),
      Jidoka.Capabilities.Catalog,
      Jidoka.Jido,
      {Task.Supervisor, name: Jidoka.RuntimeTaskSupervisor},
      Jidoka.Onboarding.GuideSession,
      {Task.Supervisor, name: Jidoka.Agents.ScheduleTaskSupervisor},
      {Jidoka.Agents.ScheduleCoordinator, start_run: &Jidoka.Runs.start_timer_delivery/2},
      {Task.Supervisor, name: Jidoka.Ingress.DeliveryTaskSupervisor},
      Jidoka.Ingress.DeliveryCoordinator,
      {Task.Supervisor, name: Jidoka.Sessions.RecoveryTaskSupervisor},
      Jidoka.Sessions.RecoveryCoordinator,
      {Task.Supervisor, name: Jidoka.Chat.RecoveryTaskSupervisor},
      Jidoka.Chat.RecoveryCoordinator,
      {Task.Supervisor, name: Jidoka.Runs.RecoveryTaskSupervisor},
      Jidoka.Runs.RecoveryCoordinator,
      JidokaOps.MCP.Supervisor,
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
      reconcile_runtime: Application.get_env(:jidoka, :reconcile_runtime, true)
    ]
  end
end
