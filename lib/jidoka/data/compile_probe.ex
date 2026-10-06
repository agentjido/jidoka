defmodule Jidoka.Data.CompileProbe do
  @moduledoc false

  use Jidoka.Data.Resource, domain: nil

  postgres do
    repo(Jidoka.Repo)
    polymorphic?(true)
    migrate?(false)
  end

  sqlite do
    repo(Jidoka.SqliteRepo)
    polymorphic?(true)
    migrate?(false)
  end

  actions do
    defaults [:read]
  end

  attributes do
    attribute(:id, :string, primary_key?: true, allow_nil?: false)
  end
end
