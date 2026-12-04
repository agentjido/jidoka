defmodule JidokaTest.PostgresMigrationRepo do
  @moduledoc false

  use Ecto.Repo, otp_app: :jidoka, adapter: Ecto.Adapters.Postgres
end
