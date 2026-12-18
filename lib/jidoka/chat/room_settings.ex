defmodule Jidoka.Chat.RoomSettings do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Chat.Domain

  alias Jidoka.Repo.Sqlite

  postgres do
    table "jidoka_chat_room_settings"
    repo Jidoka.Repo.Postgres

    references do
      reference :room, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_chat_room_settings"
    repo &Sqlite.ash_repo/2

    references do
      reference :room, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [:room_id, :kind, :owner_key, :access, :participants, :definition_key]
    end

    update :update do
      accept [:access, :revision]
    end
  end

  attributes do
    attribute :room_id, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :kind, :atom, allow_nil?: false, public?: true, constraints: [one_of: [:group, :dm]]
    attribute :owner_key, :string, allow_nil?: false, public?: true
    attribute :participants, :map, allow_nil?: false, public?: true, default: %{}
    attribute :definition_key, :string, allow_nil?: false, public?: true
    attribute :revision, :integer, allow_nil?: false, public?: true, default: 1

    attribute :access, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:invite_only, :open]]
  end

  relationships do
    belongs_to :room, Jidoka.Chat.Room do
      source_attribute :room_id
      define_attribute? false
      allow_nil? false
    end
  end
end
