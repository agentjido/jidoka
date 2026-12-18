defmodule Jidoka.Storage.Checkpoints.Record do
  @moduledoc false

  alias Jidoka.Repo.Sqlite

  use Jidoka.Storage.Resource,
    domain: Jidoka.Storage.Checkpoints.Domain,
    extensions: [AshJido]

  postgres do
    table "jido_persistence_records"
    repo Jidoka.Repo.Postgres
  end

  sqlite do
    table "jido_persistence_records"
    repo &Sqlite.ash_repo/2
  end

  jido do
    persistence_store()
  end
end
