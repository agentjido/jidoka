defmodule Jidoka.Repo.Postgres.Migrations.CreateJidokaIngress do
  use Ecto.Migration

  def up do
    create table(:jidoka_ingress_inboxes, primary_key: false) do
      add :agent_id,
          references(:jidoka_agents, type: :string, on_delete: :delete_all),
          primary_key: true

      add :status, :string, null: false, default: "active"
      add :current_item_id, :string
      add :lease_expires_at, :utc_datetime_usec
      add :last_received_at, :utc_datetime_usec
      add :last_delivered_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:jidoka_ingress_inboxes, :jidoka_ingress_inboxes_status,
             check: "status IN ('active', 'paused')"
           )

    create table(:jidoka_ingress_items, primary_key: false) do
      add :id, :string, primary_key: true

      add :agent_id,
          references(:jidoka_ingress_inboxes,
            column: :agent_id,
            type: :string,
            on_delete: :delete_all
          ),
          null: false

      add :signal_id, :string, null: false
      add :signal_source, :text, null: false
      add :signal_type, :string, null: false
      add :signal_subject, :text
      add :envelope, :map, null: false
      add :state, :string, null: false, default: "available"
      add :attempt_count, :integer, null: false, default: 0
      add :available_at, :utc_datetime_usec, null: false
      add :claim_id, :string
      add :claimed_until, :utc_datetime_usec
      add :failure_code, :string
      add :failure_details, :map, null: false, default: %{}
      add :received_at, :utc_datetime_usec, null: false
      add :completed_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create constraint(:jidoka_ingress_items, :jidoka_ingress_items_state,
             check: "state IN ('available', 'claimed', 'completed', 'dead_letter', 'discarded')"
           )

    create constraint(:jidoka_ingress_items, :jidoka_ingress_items_attempt_count_nonnegative,
             check: "attempt_count >= 0"
           )

    create unique_index(
             :jidoka_ingress_items,
             [:agent_id, :signal_source, :signal_id],
             name: :jidoka_ingress_items_signal_identity_index
           )

    create index(:jidoka_ingress_items, [:state, :available_at, :agent_id],
             name: :jidoka_ingress_items_runnable_index
           )

    create unique_index(:jidoka_ingress_items, [:claim_id],
             name: :jidoka_ingress_items_claim_index,
             where: "claim_id IS NOT NULL"
           )

    create table(:jidoka_ingress_credentials, primary_key: false) do
      add :id, :string, primary_key: true

      add :agent_id,
          references(:jidoka_ingress_inboxes,
            column: :agent_id,
            type: :string,
            on_delete: :delete_all
          ),
          null: false

      add :token_hash, :binary, null: false
      add :token_prefix, :string, null: false
      add :last_used_at, :utc_datetime_usec
      add :revoked_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:jidoka_ingress_credentials, [:token_hash])

    create index(:jidoka_ingress_credentials, [:agent_id, :revoked_at],
             name: :jidoka_ingress_credentials_agent_active_index
           )

    create table(:jidoka_ingress_lifecycle_entries, primary_key: false) do
      add :id, :string, primary_key: true

      add :item_id,
          references(:jidoka_ingress_items, type: :string, on_delete: :delete_all),
          null: false

      add :transition, :string, null: false
      add :from_state, :string
      add :to_state, :string, null: false
      add :reason, :text
      add :metadata, :map, null: false, default: %{}
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:jidoka_ingress_lifecycle_entries, [:item_id, :inserted_at],
             name: :jidoka_ingress_lifecycle_item_history_index
           )
  end

  def down do
    drop table(:jidoka_ingress_lifecycle_entries)
    drop table(:jidoka_ingress_credentials)
    drop table(:jidoka_ingress_items)
    drop table(:jidoka_ingress_inboxes)
  end
end
