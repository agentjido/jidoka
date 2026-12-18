defmodule Jidoka.Chat.RoomMessage do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Chat.Domain

  alias Jidoka.Repo.Sqlite

  postgres do
    table "jidoka_chat_messages"
    repo Jidoka.Repo.Postgres

    migration_types id: {:varchar, 255},
                    room_id: {:varchar, 255},
                    thread_id: {:varchar, 255},
                    reply_to_id: {:varchar, 255},
                    thread_activity_sequence: :bigint,
                    thread_reply_count: :bigint,
                    sequence: :bigint,
                    occurred_at_ms: :bigint

    migration_defaults inserted_at: "nil", thread_reply_count: "0"
    identity_index_names room_sequence: "jidoka_chat_messages_room_sequence_index"

    custom_indexes do
      index [:room_id, :inserted_at], name: "jidoka_chat_messages_room_activity_index"
      index [:room_id, :thread_id, :sequence], name: "jidoka_chat_messages_thread_sequence_index"

      index [:room_id, :thread_activity_sequence],
        name: "jidoka_chat_messages_threads_activity_index"

      index [:room_id, :author_key, :sequence], name: "jidoka_chat_messages_author_sequence_index"

      index [:room_id, :reply_author_key, :sequence],
        name: "jidoka_chat_messages_reply_author_sequence_index"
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
    repo &Sqlite.ash_repo/2

    migration_types id: {:varchar, 255},
                    room_id: {:varchar, 255},
                    thread_id: {:varchar, 255},
                    reply_to_id: {:varchar, 255},
                    thread_activity_sequence: :bigint,
                    thread_reply_count: :bigint,
                    sequence: :bigint,
                    occurred_at_ms: :bigint

    migration_defaults inserted_at: "nil", thread_reply_count: "0"
    identity_index_names room_sequence: "jidoka_chat_messages_room_sequence_index"

    custom_indexes do
      index [:room_id, :inserted_at], name: "jidoka_chat_messages_room_activity_index"
      index [:room_id, :thread_id, :sequence], name: "jidoka_chat_messages_thread_sequence_index"

      index [:room_id, :thread_activity_sequence],
        name: "jidoka_chat_messages_threads_activity_index"

      index [:room_id, :author_key, :sequence], name: "jidoka_chat_messages_author_sequence_index"

      index [:room_id, :reply_author_key, :sequence],
        name: "jidoka_chat_messages_reply_author_sequence_index"
    end

    references do
      reference :room, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [
        :id,
        :room_id,
        :sequence,
        :payload,
        :occurred_at_ms,
        :thread_id,
        :reply_to_id,
        :author_key,
        :reply_author_key,
        :search_text
      ]
    end

    update :record_reply do
      accept [:thread_activity_sequence]
      change atomic_update(:thread_reply_count, expr(thread_reply_count + 1))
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
    attribute :thread_id, :string, public?: true, constraints: [max_length: 255]
    attribute :reply_to_id, :string, public?: true, constraints: [max_length: 255]
    attribute :author_key, :string, public?: true
    attribute :reply_author_key, :string, public?: true
    attribute :thread_activity_sequence, :integer, public?: true
    attribute :thread_reply_count, :integer, public?: true, allow_nil?: false, default: 0

    attribute :sequence, :integer do
      allow_nil? false
      public? true
      constraints min: 1
    end

    attribute :payload, :map, allow_nil?: false, public?: true

    attribute :search_text, :string,
      allow_nil?: false,
      public?: false,
      default: "",
      constraints: [allow_empty?: true, trim?: false]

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
    has_many :thread_replies, __MODULE__ do
      destination_attribute :thread_id
    end

    has_many :mentions, Jidoka.Chat.MessageMention do
      destination_attribute :message_id
    end

    belongs_to :room, Jidoka.Chat.Room do
      source_attribute :room_id
      destination_attribute :id
      define_attribute? false
      allow_nil? false
    end
  end
end
