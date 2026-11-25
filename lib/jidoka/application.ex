defmodule Jidoka.Application do
  use Boundary,
    top_level?: true,
    deps: [Jidoka, JidokaLink, JidokaWeb]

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
      # Owns the telemetry handler for completed ReqLLM streams.
      Jidoka.Inference.Usage.StreamTracker,
      JidokaLink.MCP,
      {Jidoka.Startup, []},
      jido_instance(),
      chat_runtime(),
      chat_replies(),
      JidokaWeb.Endpoint,
      Jidoka.System.upgrade_check_child()
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp jido_instance do
    if Application.get_env(:jidoka, :jido_enabled) != false,
      do: Jidoka.Jido
  end

  defp chat_replies do
    if Application.get_env(:jidoka, :jido_enabled) != false,
      do: Jidoka.Runtime.chat_reply_child()
  end

  defp chat_runtime do
    if Application.get_env(:jidoka, :jido_enabled) != false,
      do: Jidoka.Chat.runtime_child()
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    JidokaWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
