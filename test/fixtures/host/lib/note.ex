defmodule Pickle.Note do
  @moduledoc false

  use Ash.Resource, domain: Pickle.Domain, data_layer: AshPostgres.DataLayer

  postgres do
    table "notes"
    repo Pickle.Repo
  end

  attributes do
    uuid_primary_key :id
  end

  actions do
    defaults [:read, :create]
  end
end
