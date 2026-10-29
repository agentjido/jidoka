defmodule Jidoka.Storage.JidoStore do
  @moduledoc false

  use Jidoka.Storage.Resource,
    domain: Jidoka.Storage.Domain,
    extensions: [AshJido]

  postgres do
    table "jido_persistence_records"
    repo Jidoka.Repo.Postgres
  end

  sqlite do
    table "jido_persistence_records"
    repo &Jidoka.Repo.Sqlite.ash_repo/2
  end

  jido do
    persistence_store()
  end
end
