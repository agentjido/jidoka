defmodule Jidoka.Chat.Summary do
  @moduledoc false

  use Jidoka.Storage.Resource, domain: Jidoka.Chat.Domain

  alias Jidoka.Repo.Sqlite

  postgres do
    table "jidoka_chat_summaries"
    repo Jidoka.Repo.Postgres

    references do
      reference :room, on_delete: :delete
    end
  end

  sqlite do
    table "jidoka_chat_summaries"
    repo &Sqlite.ash_repo/2

    references do
      reference :room, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :create do
      accept [:room_id, :scope, :revision, :first_sequence, :last_sequence, :text, :sources]
    end
  end

  attributes do
    attribute :room_id, :string, allow_nil?: false, primary_key?: true, public?: true
    attribute :scope, :string, allow_nil?: false, primary_key?: true, public?: true
    attribute :revision, :integer, allow_nil?: false, primary_key?: true, public?: true
    attribute :first_sequence, :integer, allow_nil?: false, public?: true
    attribute :last_sequence, :integer, allow_nil?: false, public?: true
    attribute :text, :string, allow_nil?: false, public?: true
    attribute :sources, :map, allow_nil?: false, public?: true
  end

  relationships do
    belongs_to :room, Jidoka.Chat.Room do
      source_attribute :room_id
      define_attribute? false
      allow_nil? false
    end
  end
end
