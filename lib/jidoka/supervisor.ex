defmodule Jidoka.Supervisor do
  use Boundary,
    top_level?: true,
    deps: [Jidoka, JidokaLink]

  @moduledoc "Supervises one Jidoka runtime without starting a web endpoint."

  use Supervisor

  @doc "Starts the Jidoka runtime under the calling application."
  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(opts), do: Supervisor.init(children(opts), strategy: :rest_for_one)

  @doc false
  def children(opts \\ []) do
    [
      Jidoka.Vault,
      Jidoka.Storage.repo(),
      {AshAuthentication.Supervisor, otp_app: :jidoka},
      {Phoenix.PubSub, name: Jidoka.PubSub},
      Jidoka.Inference.Usage.StreamTracker,
      JidokaLink.MCP,
      {Jidoka.Startup, Keyword.get(opts, :startup, [])}
    ] ++ runtime_children()
  end

  @doc false
  def standalone_storage_credentials do
    Jidoka.Storage.sync_object_credentials(environment: :standalone)
  end

  defp runtime_children do
    if Application.get_env(:jidoka, :jido_enabled) == false do
      []
    else
      [
        Jidoka.Jido,
        Jidoka.Chat.runtime_child(),
        Jidoka.Runtime.chat_reply_child(),
        Jidoka.Runtime.test_run_child()
      ]
    end
  end
end
