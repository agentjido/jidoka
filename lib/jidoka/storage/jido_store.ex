defmodule Jidoka.Storage.JidoStore do
  @moduledoc false

  use Jidoka.Resource,
    domain: Jidoka.Storage,
    extensions: [AshJido]

  postgres do
    table "jido_persistence_records"
    repo Jidoka.Repo
  end

  sqlite do
    table "jido_persistence_records"
    repo Jidoka.SqliteRepo
  end

  jido do
    persistence_store()
  end
end
