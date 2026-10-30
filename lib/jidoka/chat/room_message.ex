defmodule Jidoka.Chat.RoomMessage do
  @moduledoc false

  use Jidoka.Storage.Database.Resource, domain: Jidoka.Chat.Domain

  postgres do
    table "jidoka_chat_messages"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    room_id: {:varchar, 255},
                    sequence: :bigint,
                    occurred_at_ms: :bigint

    migration_defaults inserted_at: "nil"
    identity_index_names room_sequence: "jidoka_chat_messages_room_sequence_index"

    custom_indexes do
      index [:room_id, :inserted_at], name: "jidoka_chat_messages_room_activity_index"
    end

    check_constraints do
      check_constraint :sequence, "jidoka_chat_messages_sequence_positive", check: "sequence > 0"

      check_constraint :occurred_at_ms, "jidoka_chat_messages_occurred_at_nonnegative",
        check: "occurred_at_ms >= 0"
    end

    references do
      reference :room, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_chat_messages"
    repo &Jidoka.Repo.Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    room_id: {:varchar, 255},
                    sequence: :bigint,
                    occurred_at_ms: :bigint

    migration_defaults inserted_at: "nil"
    identity_index_names room_sequence: "jidoka_chat_messages_room_sequence_index"

    custom_indexes do
      index [:room_id, :inserted_at], name: "jidoka_chat_messages_room_activity_index"
    end

    references do
      reference :room, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [:id, :room_id, :sequence, :payload, :occurred_at_ms]
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil? false
      primary_key? true
      public? true
      constraints max_length: 255
    end

    attribute :room_id, :string, allow_nil?: false, public?: true

    attribute :sequence, :integer do
      allow_nil? false
      public? true
      constraints min: 1
    end

    attribute :payload, :map, allow_nil?: false, public?: true

    attribute :occurred_at_ms, :integer do
      allow_nil? false
      public? true
      constraints min: 0
    end

    create_timestamp :inserted_at
  end

  identities do
    identity :room_sequence, [:room_id, :sequence]
  end

  relationships do
    belongs_to :room, Jidoka.Chat.Room do
      source_attribute :room_id
      destination_attribute :id
      define_attribute? false
      allow_nil? false
    end
  end
end
