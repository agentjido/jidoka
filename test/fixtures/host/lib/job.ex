defmodule Pickle.Job do
  @moduledoc false

  use Ash.Resource, domain: Pickle.Domain, data_layer: AshPostgres.DataLayer

  postgres do
    table "jobs"
    repo Pickle.Repo
    migrate? false
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false

    attribute :state, :atom,
      allow_nil?: false,
      constraints: [one_of: [:queued, :done]],
      default: :queued

    attribute :lock_version, :integer, allow_nil?: false, default: 1
  end

  actions do
    defaults [:read, create: [:id]]

    update :transition do
      primary? true
      accept [:state]
      require_atomic? false
      change optimistic_lock(:lock_version)
    end
  end
end
