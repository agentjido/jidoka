defmodule Jidoka.Chat.MessageMention do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Chat.Domain

  alias Jidoka.Repo.Sqlite

  postgres do
    table "jidoka_chat_message_mentions"
    repo Jidoka.Repo.Postgres
    migration_types room_id: {:varchar, 255}, sequence: :bigint, message_id: {:varchar, 255}

    custom_indexes do
      index [:message_id]
    end

    references do
      reference :message, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_chat_message_mentions"
    repo &Sqlite.ash_repo/2
    migration_types room_id: {:varchar, 255}, sequence: :bigint, message_id: {:varchar, 255}

    custom_indexes do
      index [:message_id]
    end

    references do
      reference :message, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [:room_id, :principal_key, :sequence, :message_id]
    end
  end

  attributes do
    attribute :room_id, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :principal_key, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :sequence, :integer, primary_key?: true, allow_nil?: false, public?: true
    attribute :message_id, :string, allow_nil?: false, public?: true
  end

  relationships do
    belongs_to :message, Jidoka.Chat.RoomMessage do
      source_attribute :message_id
      define_attribute? false
      allow_nil? false
      public? true
    end
  end
end
