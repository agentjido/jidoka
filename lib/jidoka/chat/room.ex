defmodule Jidoka.Chat.Room do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Chat.Domain

  alias Jidoka.Repo.Sqlite

  postgres do
    table "jidoka_chat_rooms"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    owner_user_id: {:varchar, 36},
                    title: :text,
                    status: {:varchar, 255}

    migration_defaults title: ~s("New room"),
                       status: ~s("open"),
                       members: "%{}",
                       metadata: "%{}",
                       inserted_at: "nil",
                       updated_at: "nil"

    custom_indexes do
      index [:owner_user_id, :updated_at], name: "jidoka_chat_rooms_owner_activity_index"
    end

    check_constraints do
      check_constraint :status, "jidoka_chat_rooms_status", check: "status IN ('open', 'closed')"
    end
  end

  sqlite do
    table "jidoka_chat_rooms"
    repo &Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    owner_user_id: {:varchar, 36},
                    title: :text,
                    status: {:varchar, 255}

    migration_defaults title: ~s("New room"),
                       status: ~s("open"),
                       members: "%{}",
                       metadata: "%{}",
                       inserted_at: "nil",
                       updated_at: "nil"

    custom_indexes do
      index [:owner_user_id, :updated_at], name: "jidoka_chat_rooms_owner_activity_index"
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [:id, :owner_user_id, :title, :status, :members, :metadata]
    end

    update :update do
      require_atomic? false
      accept [:title, :status, :members, :metadata]
    end

    destroy :destroy
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      public? true
      constraints max_length: 255, match: ~r/^room_[A-Za-z0-9_-]+$/
    end

    attribute :owner_user_id, :string do
      allow_nil? false
      public? true
      constraints max_length: 36
    end

    attribute :title, :string do
      allow_nil? false
      public? true
      default "New room"
      constraints max_length: 200
    end

    attribute :status, :atom do
      allow_nil? false
      public? true
      default :open
      constraints one_of: [:open, :closed]
    end

    attribute :members, :map, allow_nil?: false, public?: true, default: %{"items" => []}
    attribute :metadata, :map, allow_nil?: false, public?: true, default: %{}
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    has_one :settings, Jidoka.Chat.RoomSettings do
      destination_attribute :room_id
    end

    has_many :memberships, Jidoka.Chat.Membership do
      destination_attribute :room_id
    end
  end
end
