defmodule Jidoka.Chat.ReplyWork do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Chat.Domain

  alias Jidoka.Repo.Sqlite

  postgres do
    table "jidoka_chat_reply_work"
    repo Jidoka.Repo.Postgres

    custom_indexes do
      index [:status, :retry_after, :sequence], name: "jidoka_chat_reply_work_ready_index"
      index [:room_id, :agent_id, :scope, :sequence], name: "jidoka_chat_reply_work_scope_index"
    end

    references do
      reference :room, on_delete: :delete
      reference :trigger, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_chat_reply_work"
    repo &Sqlite.ash_repo/2

    custom_indexes do
      index [:status, :retry_after, :sequence], name: "jidoka_chat_reply_work_ready_index"
      index [:room_id, :agent_id, :scope, :sequence], name: "jidoka_chat_reply_work_scope_index"
    end

    references do
      reference :room, on_delete: :delete
      reference :trigger, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [:id, :room_id, :agent_id, :trigger_id, :scope, :sequence]
    end

    update :update do
      accept [:status, :retry_after, :session_id, :context, :failure]
    end
  end

  attributes do
    attribute :id, :string, primary_key?: true, public?: true, allow_nil?: false
    attribute :room_id, :string, public?: true, allow_nil?: false
    attribute :agent_id, :string, public?: true, allow_nil?: false
    attribute :trigger_id, :string, public?: true, allow_nil?: false
    attribute :scope, :string, public?: true, allow_nil?: false
    attribute :sequence, :integer, public?: true, allow_nil?: false
    attribute :retry_after, :integer, public?: true, allow_nil?: false, default: 0
    attribute :session_id, :string, public?: true
    attribute :context, :map, public?: true
    attribute :failure, :string, public?: true

    attribute :status, :atom,
      public?: true,
      allow_nil?: false,
      default: :pending,
      constraints: [one_of: [:pending, :prepared, :published, :done]]
  end

  relationships do
    belongs_to :room, Jidoka.Chat.Room do
      source_attribute :room_id
      define_attribute? false
      allow_nil? false
    end

    belongs_to :trigger, Jidoka.Chat.RoomMessage do
      source_attribute :trigger_id
      define_attribute? false
      allow_nil? false
    end
  end
end
