defmodule JidokaLink.Operations.System do
  @moduledoc false

  def operations do
    [
      local: [
        health: 0,
        upgrade_status: 0,
        set_automatic_upgrade_checks: 1,
        check_for_upgrade: 0,
        subscribe_to_upgrades: 0
      ]
    ]
  end

  def local(:health), do: Jidoka.system_health()
  def local(:upgrade_status), do: Jidoka.upgrade_status()

  def local({:set_automatic_upgrade_checks, enabled}) when is_boolean(enabled),
    do: Jidoka.set_automatic_upgrade_checks(enabled)

  def local(:check_for_upgrade), do: Jidoka.check_for_upgrade()
  def local(:subscribe_to_upgrades), do: Jidoka.subscribe_to_upgrades()
end
