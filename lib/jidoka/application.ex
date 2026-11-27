defmodule Jidoka.Application do
  use Boundary,
    top_level?: true,
    deps: [Jidoka, Jidoka.Supervisor, JidokaWeb]

  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    children = if Application.get_env(:jidoka, :autostart, false), do: children(), else: []
    Supervisor.start_link(children, strategy: :rest_for_one, name: Jidoka.ApplicationSupervisor)
  end

  @doc false
  def children do
    [
      JidokaWeb.Telemetry,
      {DNSCluster, query: Application.get_env(:jidoka, :dns_cluster_query) || :ignore},
      {Jidoka.Supervisor,
       [startup: [storage_credentials: &Jidoka.Supervisor.standalone_storage_credentials/0]]},
      JidokaWeb.Endpoint,
      Jidoka.System.upgrade_check_child()
    ]
    |> Enum.reject(&is_nil/1)
  end

  @impl true
  def config_change(changed, _new, removed) do
    if Process.whereis(JidokaWeb.Endpoint), do: JidokaWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
