defmodule JidokaLink.Operations.System do
  @moduledoc false

  def operations, do: [local: [health: 0]]

  def local(:health), do: Jidoka.system_health()
end
