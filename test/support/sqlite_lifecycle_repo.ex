defmodule JidokaTest.SqliteLifecycleRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :jidoka,
    adapter: Ecto.Adapters.Sediment
end
