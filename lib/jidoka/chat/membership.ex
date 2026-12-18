defmodule Jidoka.Chat.Membership do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Chat.Domain

  alias Jidoka.Repo.Sqlite

  postgres do
    table "jidoka_chat_memberships"
    repo Jidoka.Repo.Postgres

    references do
      reference :room, on_delete: :delete
    end

    custom_indexes do
      index [:principal_key, :active, :room_id], name: "jidoka_chat_memberships_principal_index"
    end
  end

  sqlite do
    table "jidoka_chat_memberships"
    repo &Sqlite.ash_repo/2

    references do
      reference :room, on_delete: :delete
    end

    custom_indexes do
      index [:principal_key, :active, :room_id], name: "jidoka_chat_memberships_principal_index"
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [:room_id, :principal_key, :active, :response_policy]
    end

    update :update do
      accept [:active, :response_policy]
    end
  end

  attributes do
    attribute :room_id, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :principal_key, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :active, :boolean, allow_nil?: false, public?: true, default: true

    attribute :response_policy, :atom,
      allow_nil?: false,
      public?: true,
      default: :manual,
      constraints: [one_of: [:always, :mentioned, :manual]]
  end

  relationships do
    belongs_to :room, Jidoka.Chat.Room do
      source_attribute :room_id
      define_attribute? false
      allow_nil? false
    end
  end
end
