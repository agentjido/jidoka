defmodule Jidoka.System do
  use Boundary, deps: [Jidoka.Release, Jidoka.Settings]

  @moduledoc "Reports storage health and checks for application upgrades."

  alias Jidoka.System.{AdminHistory, UpgradeCheck}

  @doc false
  def admin_history_child(services) do
    {AdminHistory, [{"Upgrade check", UpgradeCheck} | services]}
  end

  @doc "Returns observed service and reply queue events for this VM."
  defdelegate admin_events(filter), to: AdminHistory, as: :events

  @doc false
  def upgrade_check_child do
    UpgradeCheck.child(Application.get_env(:jidoka, :upgrade_repository), installed_version())
  end

  @doc "Reads the last upgrade check result."
  def upgrade_status, do: UpgradeCheck.status(installed_version())

  @doc "Reports how this application is configured to start and check for updates."
  def configuration do
    %{
      autostart?: Application.get_env(:jidoka, :autostart, false),
      upgrade_source_configured?: is_binary(Application.get_env(:jidoka, :upgrade_repository)),
      upgrade_worker_running?: is_pid(Process.whereis(UpgradeCheck))
    }
  end

  @doc "Saves the preference for automatic upgrade checks."
  def set_automatic_upgrade_checks(enabled), do: UpgradeCheck.set_automatic(enabled)

  @doc "Checks the release source for an upgrade."
  def check_for_upgrade, do: UpgradeCheck.check()

  @doc "Subscribes the calling process to upgrade status changes."
  def subscribe_to_upgrades, do: UpgradeCheck.subscribe()

  defp installed_version, do: Application.spec(:jidoka, :vsn) |> to_string()

  @doc "Returns the current system health summary."
  @spec health() :: map()
  def health do
    case Jidoka.Release.audit_report() do
      {:ok, audit} ->
        %{
          status: :healthy,
          target: audit.compiled_target,
          agent_count: audit.agent_count,
          revision_count: audit.revision_count
        }

      {:error, reason} ->
        %{status: :unavailable, error: reason}
    end
  end
end
