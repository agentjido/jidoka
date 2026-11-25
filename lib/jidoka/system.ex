defmodule Jidoka.System do
  use Boundary, deps: [Jidoka.Release, Jidoka.Settings]

  @moduledoc "Reports storage health and checks for application upgrades."

  alias Jidoka.System.UpgradeCheck

  @doc false
  def upgrade_check_child do
    UpgradeCheck.child(Application.get_env(:jidoka, :upgrade_repository), installed_version())
  end

  def upgrade_status, do: UpgradeCheck.status(installed_version())
  def set_automatic_upgrade_checks(enabled), do: UpgradeCheck.set_automatic(enabled)
  def check_for_upgrade, do: UpgradeCheck.check()
  def subscribe_to_upgrades, do: UpgradeCheck.subscribe()

  defp installed_version, do: Application.spec(:jidoka, :vsn) |> to_string()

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
