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
  def init(opts) do
    repo = Jidoka.Storage.repo()

    if Jidoka.Storage.shared_repo?(repo) and is_nil(Process.whereis(repo)) do
      raise ArgumentError, "start #{inspect(repo)} before Jidoka.Supervisor"
    end

    Supervisor.init(children(opts), strategy: :rest_for_one)
  end

  @doc false
  def children(opts \\ []) do
    [JidokaLink, Jidoka.Vault] ++
      repo_children() ++
      [
        {AshAuthentication.Supervisor, otp_app: :jidoka},
        {Phoenix.PubSub, name: Jidoka.PubSub},
        Jidoka.Inference.Usage.StreamTracker,
        JidokaLink.MCP,
        {Jidoka.Startup, Keyword.get(opts, :startup, [])}
      ] ++
      declaration_children(opts) ++
      Jidoka.Storage.history_children() ++
      admin_children() ++ runtime_children(opts)
  end

  @doc false
  def standalone_storage_credentials do
    Jidoka.Storage.sync_object_credentials(environment: :standalone)
  end

  defp repo_children do
    repo = Jidoka.Storage.repo()
    if Jidoka.Storage.shared_repo?(repo), do: [], else: [repo]
  end

  # A host declares its Agents with or without the runtime. Standalone
  # Jidoka declares the built-in templates, which only the runtime uses.
  defp declaration_children(opts) do
    case Keyword.fetch(opts, :host_declarations) do
      {:ok, declaration} -> [{Jidoka.Agents.Declarations, declaration}]
      :error -> if runtime?(), do: [{Jidoka.Agents.Declarations, :builtin}], else: []
    end
  end

  defp runtime?, do: Application.get_env(:jidoka, :jido_enabled) != false

  defp admin_children do
    if Application.get_env(:jidoka, :dev_routes, false) do
      {reply_worker, _options} = Jidoka.Runtime.chat_reply_child()
      {_, test_worker} = Jidoka.Runtime.test_run_child()

      [
        Jidoka.System.admin_history_child([
          {"Jido runtime", Jidoka.Jido},
          {"Chat reply worker", reply_worker},
          {"Agent test runs", Keyword.fetch!(test_worker, :name)}
        ])
      ]
    else
      []
    end
  end

  defp runtime_children(opts) do
    if Application.get_env(:jidoka, :jido_enabled) == false do
      []
    else
      telemetry =
        case Keyword.get(opts, :ai_telemetry, :jidoka) do
          :jidoka -> [Jido.Telemetry.AI]
          :host -> []
        end

      telemetry ++
        [
          Jidoka.Jido,
          Jidoka.Runtime.headless_task_child(),
          Jidoka.Runtime.reviews_child()
        ] ++
        Jidoka.Agents.runtime_children() ++
        [
          Jidoka.Chat.runtime_child(),
          Jidoka.Runtime.chat_reply_child(),
          Jidoka.Runtime.turn_history_child(),
          Jidoka.Runtime.test_run_child(),
          Jidoka.Runtime.schedules_child()
        ]
    end
  end
end
