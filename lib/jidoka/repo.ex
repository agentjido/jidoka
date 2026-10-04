defmodule Jidoka.Repo do
  use Ecto.Repo,
    otp_app: :jidoka,
    adapter: Ecto.Adapters.Postgres
end
