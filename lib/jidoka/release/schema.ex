defmodule Jidoka.Release.Schema do
  @moduledoc false

  @desktop_migration 20_261_031_143_257
  @server_migration 20_261_031_143_250
  @definition_migration 20_261_123_200_000
  @desktop_chat_history_migration 20_261_124_135_457
  @server_chat_history_migration 20_261_124_135_458
  @desktop_chat_rooms_migration 20_261_124_140_814
  @server_chat_rooms_migration 20_261_124_140_815
  @chat_search_migration 20_261_124_141_307
  @desktop_chat_work_migration 20_261_124_141_308
  @server_chat_work_migration 20_261_124_141_309
  @realms_migration 20_261_124_211_630
  @server_realm_profiles_migration 20_261_124_212_355
  @desktop_realm_profiles_migration 20_261_124_212_356
  @server_auth_migration 20_261_125_154_625
  @desktop_auth_migration 20_261_125_154_626
  @agent_drafts_migration 20_261_128_180_000
  @revision_proposals_migration 20_261_129_022_500
  @chat_turn_events_migration 20_261_129_204_253
  @server_turn_payload_migration 20_261_129_205_530
  @desktop_turn_payload_migration 20_261_129_205_531

  @desktop_turn_history_migration 20_261_207_132_703
  @server_turn_history_migration 20_261_207_132_716
  @server_recent_history_migration 20_261_207_144_451

  @shared_migrations [
    @definition_migration,
    @chat_search_migration,
    @realms_migration,
    @agent_drafts_migration,
    @revision_proposals_migration,
    @chat_turn_events_migration
  ]

  @target_migrations %{
    desktop: [
      @desktop_migration,
      @desktop_chat_history_migration,
      @desktop_chat_rooms_migration,
      @desktop_chat_work_migration,
      @desktop_realm_profiles_migration,
      @desktop_auth_migration,
      @desktop_turn_payload_migration,
      @desktop_turn_history_migration,
      20_261_213_005_754,
      20_261_213_022_752,
      20_261_223_224_016
    ],
    server: [
      @server_migration,
      @server_chat_history_migration,
      @server_chat_rooms_migration,
      @server_chat_work_migration,
      @server_realm_profiles_migration,
      @server_auth_migration,
      @server_turn_payload_migration,
      @server_turn_history_migration,
      @server_recent_history_migration,
      20_261_213_005_757,
      20_261_213_022_809,
      20_261_223_224_014
    ]
  }

  @required_columns %{
    "jidoka_runtime_work" =>
      ~w(agent_id definition_id definition_version binding_digest work_state turn_id waiting last_outcome session_id),
    "jidoka_agent_drafts" =>
      ~w(id owner_id room_id version document proposal approved inserted_at),
    "jidoka_agent_revision" =>
      ~w(agent_id version document inference_connection_id restored_from inserted_at),
    "jidoka_realms" => ~w(id profile_id config archived inserted_at updated_at),
    "jidoka_realm_profiles" => ~w(id name provider config inserted_at updated_at),
    "jidoka_auth_tokens" => ~w(jti subject expires_at purpose extra_data created_at updated_at),
    "jidoka_identity_bindings" =>
      ~w(id strategy subject user_id access_token access_token_expires_at refresh_token revoked_at inserted_at),
    "jidoka_link_credentials" =>
      ~w(id owner_id binding_id label transport grants digest expires_at revoked_at inserted_at),
    "jido_persistence_records" => ~w(key value write_token),
    "jidoka_chat_agent_bindings" =>
      ~w(id room_id agent_id participant_ref response_policy status inserted_at updated_at),
    "jidoka_chat_messages" =>
      ~w(id room_id sequence payload occurred_at_ms inserted_at thread_id reply_to_id author_key reply_author_key thread_activity_sequence thread_reply_count search_text),
    "jidoka_chat_message_mentions" => ~w(room_id principal_key sequence message_id),
    "jidoka_chat_memberships" => ~w(room_id principal_key active response_policy),
    "jidoka_chat_room_settings" =>
      ~w(room_id kind owner_key access definition_key participants revision),
    "jidoka_chat_summaries" =>
      ~w(room_id scope revision first_sequence last_sequence text sources),
    "jidoka_chat_reply_work" =>
      ~w(id room_id agent_id trigger_id scope sequence status retry_after session_id context failure history_pending_at),
    "jidoka_chat_turn_events" => ~w(id turn_id at stage details payload),
    "jidoka_chat_rooms" =>
      ~w(id owner_user_id title status members metadata inserted_at updated_at),
    "jidoka_inference_usage" =>
      ~w(id operation provider model status duration_us input_tokens output_tokens total_tokens cache_read_tokens cache_write_tokens reasoning_tokens total_cost inserted_at connection_id connection_version),
    "jidoka_inference_connections" => ~w(id name model encrypted_api_key inserted_at updated_at),
    "jidoka_provider_credentials" => ~w(provider encrypted_api_key inserted_at updated_at),
    "jidoka_storage_credentials" =>
      ~w(name encrypted_access_key_id encrypted_secret_access_key encrypted_session_token inserted_at updated_at),
    "jidoka_settings" =>
      ~w(id scope_type scope_id key value schema_version updated_by inserted_at updated_at),
    "jidoka_users" => ~w(id node_owner email name hashed_password inserted_at updated_at)
  }

  @column_types %{
    desktop: %{
      "jidoka_runtime_work" => %{
        "agent_id" => ["text"],
        "definition_id" => ["text"],
        "definition_version" => ["integer"],
        "binding_digest" => ["text"],
        "work_state" => ["text"],
        "turn_id" => ["text"],
        "waiting" => ["text"],
        "last_outcome" => ["text"],
        "session_id" => ["text"]
      },
      "jidoka_inference_usage" => %{
        "id" => ["text"],
        "operation" => ["text"],
        "provider" => ["text"],
        "model" => ["text"],
        "connection_id" => ["text"],
        "connection_version" => ["integer"],
        "status" => ["text"],
        "duration_us" => ["integer"],
        "input_tokens" => ["integer"],
        "output_tokens" => ["integer"],
        "total_tokens" => ["integer"],
        "cache_read_tokens" => ["integer"],
        "cache_write_tokens" => ["integer"],
        "reasoning_tokens" => ["integer"],
        "total_cost" => ["numeric"],
        "inserted_at" => ["text"]
      },
      "jidoka_agent_revision" => %{
        "agent_id" => ["text"],
        "inference_connection_id" => ["text"],
        "version" => ["integer"],
        "document" => ["text"],
        "restored_from" => ["integer"],
        "inserted_at" => ["text"]
      },
      "jidoka_auth_tokens" => %{
        "jti" => ["varchar"],
        "subject" => ["text"],
        "expires_at" => ["text"],
        "purpose" => ["varchar"],
        "created_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jido_persistence_records" => %{
        "key" => ["blob"],
        "value" => ["blob"],
        "write_token" => ["blob"]
      },
      "jidoka_chat_agent_bindings" => %{
        "id" => ["varchar"],
        "room_id" => ["varchar"],
        "agent_id" => ["varchar"],
        "participant_ref" => ["text"],
        "response_policy" => ["varchar"],
        "status" => ["varchar"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_chat_messages" => %{
        "id" => ["varchar"],
        "room_id" => ["varchar"],
        "sequence" => ["integer"],
        "payload" => ["text"],
        "occurred_at_ms" => ["integer"],
        "inserted_at" => ["text"]
      },
      "jidoka_chat_rooms" => %{
        "id" => ["varchar"],
        "owner_user_id" => ["varchar"],
        "title" => ["text"],
        "status" => ["varchar"],
        "members" => ["text"],
        "metadata" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_inference_connections" => %{
        "id" => ["text"],
        "name" => ["text"],
        "model" => ["text"],
        "encrypted_api_key" => ["blob"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_provider_credentials" => %{
        "provider" => ["varchar"],
        "encrypted_api_key" => ["blob"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_storage_credentials" => %{
        "name" => ["varchar"],
        "encrypted_access_key_id" => ["blob"],
        "encrypted_secret_access_key" => ["blob"],
        "encrypted_session_token" => ["blob"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_settings" => %{
        "id" => ["varchar"],
        "scope_type" => ["varchar"],
        "scope_id" => ["varchar"],
        "key" => ["varchar"],
        "value" => ["text"],
        "schema_version" => ["integer"],
        "updated_by" => ["varchar"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_users" => %{
        "id" => ["varchar"],
        "node_owner" => ["integer"],
        "email" => ["citext"],
        "name" => ["varchar"],
        "hashed_password" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      }
    },
    server: %{
      "jidoka_runtime_work" => %{
        "agent_id" => ["character varying"],
        "definition_id" => ["character varying"],
        "definition_version" => ["bigint"],
        "binding_digest" => ["character varying"],
        "work_state" => ["character varying"],
        "turn_id" => ["character varying"],
        "waiting" => ["jsonb"],
        "last_outcome" => ["character varying"],
        "session_id" => ["character varying"]
      },
      "jidoka_inference_usage" => %{
        "id" => ["uuid"],
        "operation" => ["text"],
        "provider" => ["text"],
        "model" => ["text"],
        "connection_id" => ["text"],
        "connection_version" => ["integer"],
        "status" => ["text"],
        "duration_us" => ["bigint"],
        "input_tokens" => ["bigint"],
        "output_tokens" => ["bigint"],
        "total_tokens" => ["bigint"],
        "cache_read_tokens" => ["bigint"],
        "cache_write_tokens" => ["bigint"],
        "reasoning_tokens" => ["bigint"],
        "total_cost" => ["double precision"],
        "inserted_at" => ["timestamp without time zone"]
      },
      "jidoka_agent_revision" => %{
        "agent_id" => ["character varying"],
        "inference_connection_id" => ["character varying"],
        "version" => ["integer"],
        "document" => ["jsonb"],
        "restored_from" => ["integer"],
        "inserted_at" => ["timestamp without time zone"]
      },
      "jidoka_auth_tokens" => %{
        "jti" => ["character varying"],
        "subject" => ["text"],
        "expires_at" => ["timestamp without time zone"],
        "purpose" => ["character varying"],
        "created_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jido_persistence_records" => %{
        "key" => ["bytea"],
        "value" => ["bytea"],
        "write_token" => ["bytea"]
      },
      "jidoka_chat_agent_bindings" => %{
        "id" => ["character varying"],
        "room_id" => ["character varying"],
        "agent_id" => ["character varying"],
        "participant_ref" => ["jsonb"],
        "response_policy" => ["character varying"],
        "status" => ["character varying"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_chat_messages" => %{
        "id" => ["character varying"],
        "room_id" => ["character varying"],
        "sequence" => ["bigint"],
        "payload" => ["jsonb"],
        "occurred_at_ms" => ["bigint"],
        "inserted_at" => ["timestamp without time zone"]
      },
      "jidoka_chat_rooms" => %{
        "id" => ["character varying"],
        "owner_user_id" => ["character varying"],
        "title" => ["text"],
        "status" => ["character varying"],
        "members" => ["jsonb"],
        "metadata" => ["jsonb"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_inference_connections" => %{
        "id" => ["character varying"],
        "name" => ["character varying"],
        "model" => ["character varying"],
        "encrypted_api_key" => ["bytea"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_provider_credentials" => %{
        "provider" => ["character varying"],
        "encrypted_api_key" => ["bytea"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_storage_credentials" => %{
        "name" => ["character varying"],
        "encrypted_access_key_id" => ["bytea"],
        "encrypted_secret_access_key" => ["bytea"],
        "encrypted_session_token" => ["bytea"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_settings" => %{
        "id" => ["character varying"],
        "scope_type" => ["character varying"],
        "scope_id" => ["character varying"],
        "key" => ["character varying"],
        "value" => ["jsonb"],
        "schema_version" => ["bigint"],
        "updated_by" => ["character varying"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_users" => %{
        "id" => ["character varying"],
        "node_owner" => ["boolean"],
        "email" => ["user-defined"],
        "name" => ["character varying"],
        "hashed_password" => ["text"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      }
    }
  }

  @required_defaults %{
    "jidoka_chat_agent_bindings" => %{
      "participant_ref" => ["{}"],
      "response_policy" => ["mentioned"],
      "status" => ["active"]
    },
    "jidoka_chat_rooms" => %{
      "title" => ["New room"],
      "status" => ["open"],
      "members" => ["{}"],
      "metadata" => ["{}"]
    },
    "jidoka_settings" => %{
      "schema_version" => ["1"]
    },
    "jidoka_users" => %{
      "node_owner" => ["false", "0"]
    }
  }

  @nullable_columns MapSet.new([
                      {"jidoka_runtime_work", "binding_digest"},
                      {"jidoka_runtime_work", "turn_id"},
                      {"jidoka_runtime_work", "last_outcome"},
                      {"jidoka_runtime_work", "session_id"},
                      {"jidoka_agent_revision", "restored_from"},
                      {"jidoka_agent_revision", "inference_connection_id"},
                      {"jidoka_inference_usage", "provider"},
                      {"jidoka_inference_usage", "connection_id"},
                      {"jidoka_inference_usage", "connection_version"},
                      {"jidoka_inference_usage", "model"},
                      {"jidoka_inference_usage", "input_tokens"},
                      {"jidoka_inference_usage", "output_tokens"},
                      {"jidoka_inference_usage", "total_tokens"},
                      {"jidoka_inference_usage", "cache_read_tokens"},
                      {"jidoka_inference_usage", "cache_write_tokens"},
                      {"jidoka_inference_usage", "reasoning_tokens"},
                      {"jidoka_inference_usage", "total_cost"},
                      {"jidoka_settings", "updated_by"},
                      {"jidoka_storage_credentials", "encrypted_session_token"},
                      {"jidoka_users", "name"}
                    ])

  @required_primary_keys %{
    "jidoka_runtime_work" => ["agent_id"],
    "jidoka_agent_drafts" => ["id"],
    "jidoka_agent_revision" => ~w(agent_id version),
    "jidoka_realms" => ["id"],
    "jidoka_realm_profiles" => ["id"],
    "jidoka_auth_tokens" => ["jti"],
    "jidoka_identity_bindings" => ["id"],
    "jidoka_link_credentials" => ["id"],
    "jido_persistence_records" => ["key"],
    "jidoka_chat_agent_bindings" => ["id"],
    "jidoka_chat_messages" => ["id"],
    "jidoka_chat_message_mentions" => ~w(room_id principal_key sequence),
    "jidoka_chat_memberships" => ~w(room_id principal_key),
    "jidoka_chat_room_settings" => ~w(room_id),
    "jidoka_chat_summaries" => ~w(room_id scope revision),
    "jidoka_chat_reply_work" => ~w(id),
    "jidoka_chat_turn_events" => ~w(id),
    "jidoka_chat_rooms" => ["id"],
    "jidoka_inference_usage" => ["id"],
    "jidoka_inference_connections" => ["id"],
    "jidoka_provider_credentials" => ["provider"],
    "jidoka_storage_credentials" => ["name"],
    "jidoka_settings" => ["id"],
    "jidoka_users" => ["id"]
  }

  @required_indexes %{
    "jidoka_runtime_work_definition_index" => %{
      table: "jidoka_runtime_work",
      tokens: ~w(definition_id definition_version agent_id)
    },
    "jidoka_runtime_work_state_index" => %{
      table: "jidoka_runtime_work",
      tokens: ~w(work_state agent_id)
    },
    "jidoka_identity_bindings_unique_subject_index" => %{
      table: "jidoka_identity_bindings",
      tokens: ~w(unique strategy subject)
    },
    "jidoka_identity_bindings_one_per_namespace_index" => %{
      table: "jidoka_identity_bindings",
      tokens: ~w(unique user_id strategy)
    },
    "jidoka_realms_profile_id_index" => %{
      table: "jidoka_realms",
      tokens: ["profile_id"]
    },
    "jidoka_chat_reply_work_history_index" => %{
      table: "jidoka_chat_reply_work",
      tokens: ~w(status history_pending_at id)
    },
    "jidoka_chat_reply_work_ready_index" => %{
      table: "jidoka_chat_reply_work",
      tokens: ~w(status retry_after sequence)
    },
    "jidoka_chat_reply_work_scope_index" => %{
      table: "jidoka_chat_reply_work",
      tokens: ~w(room_id agent_id scope sequence)
    },
    "jidoka_chat_turn_events_turn_id_id_index" => %{
      table: "jidoka_chat_turn_events",
      tokens: ~w(turn_id id)
    },
    "jidoka_chat_memberships_principal_index" => %{
      table: "jidoka_chat_memberships",
      tokens: ~w(principal_key active room_id)
    },
    "jidoka_inference_usage_inserted_at_id_index" => %{
      table: "jidoka_inference_usage",
      tokens: ["inserted_at", "id"]
    },
    "jidoka_chat_agent_bindings_room_agent_index" => %{
      table: "jidoka_chat_agent_bindings",
      tokens: ["unique", "room_id", "agent_id"]
    },
    "jidoka_chat_messages_room_activity_index" => %{
      table: "jidoka_chat_messages",
      tokens: ["room_id", "inserted_at"]
    },
    "jidoka_chat_messages_room_sequence_index" => %{
      table: "jidoka_chat_messages",
      tokens: ["unique", "room_id", "sequence"]
    },
    "jidoka_chat_messages_thread_sequence_index" => %{
      table: "jidoka_chat_messages",
      tokens: ["room_id", "thread_id", "sequence"]
    },
    "jidoka_chat_messages_threads_activity_index" => %{
      table: "jidoka_chat_messages",
      tokens: ["room_id", "thread_activity_sequence"]
    },
    "jidoka_chat_messages_author_sequence_index" => %{
      table: "jidoka_chat_messages",
      tokens: ["room_id", "author_key", "sequence"]
    },
    "jidoka_chat_messages_reply_author_sequence_index" => %{
      table: "jidoka_chat_messages",
      tokens: ["room_id", "reply_author_key", "sequence"]
    },
    "jidoka_chat_rooms_owner_activity_index" => %{
      table: "jidoka_chat_rooms",
      tokens: ["owner_user_id", "updated_at"]
    },
    "jidoka_settings_unique_scope_key_index" => %{
      table: "jidoka_settings",
      tokens: ["unique", "scope_type", "scope_id", "key"]
    },
    "jidoka_users_single_node_owner_index" => %{
      table: "jidoka_users",
      tokens: ["unique", "node_owner", "where"]
    },
    "jidoka_users_unique_email_index" => %{
      table: "jidoka_users",
      tokens: ["unique", "email"]
    }
  }

  @required_constraints %{
    "jidoka_agent_revision_version_positive" => %{
      table: "jidoka_agent_revision",
      tokens: ["version > 0"]
    },
    "jidoka_agent_revision_restore_source" => %{
      table: "jidoka_agent_revision",
      tokens: ["restored_from > 0", "restored_from < version"]
    },
    "jidoka_chat_agent_bindings_response_policy" => %{
      table: "jidoka_chat_agent_bindings",
      tokens: ["response_policy", "always", "mentioned", "manual"]
    },
    "jidoka_chat_agent_bindings_status" => %{
      table: "jidoka_chat_agent_bindings",
      tokens: ["status", "active", "removed"]
    },
    "jidoka_chat_messages_occurred_at_nonnegative" => %{
      table: "jidoka_chat_messages",
      tokens: ["occurred_at_ms", ">= 0"]
    },
    "jidoka_chat_messages_sequence_positive" => %{
      table: "jidoka_chat_messages",
      tokens: ["sequence", "> 0"]
    },
    "jidoka_chat_rooms_status" => %{
      table: "jidoka_chat_rooms",
      tokens: ["status", "open", "closed"]
    },
    "jidoka_settings_schema_version_positive" => %{
      table: "jidoka_settings",
      tokens: ["schema_version", "> 0"]
    },
    "jidoka_settings_scope_type" => %{
      table: "jidoka_settings",
      tokens: ["scope_type", "system", "user"]
    }
  }

  @tables @required_columns |> Map.keys() |> Enum.sort()
  @tables_sql @tables |> Enum.map_join(", ", &"'#{&1}'")
  @server_history_table "jidoka_history_entries"
  @server_tables_sql @tables_sql <> ", '#{@server_history_table}'"
  @server_history_columns ~w(entry_id room_id agent_id session_id turn_id sequence at kind name body)
  @migration_source_tables ~w(jidoka_users jidoka_settings)

  @doc "Checks the schema contract for the selected database."
  @spec check(module(), function(), :desktop | :server) :: :ok | {:error, term()}
  def check(repo, query, target) do
    with {:ok, catalog} <- catalog(repo, query, target),
         :ok <- validate(catalog, target, :current) do
      :ok
    else
      {:error, reason} -> {:error, {:schema_check_failed, {:catalog, reason}}}
    end
  end

  @doc "Reads the tables, columns, and indexes for the selected database."
  @spec catalog(module(), function(), :desktop | :server) :: {:ok, map()} | {:error, term()}
  def catalog(repo, query, :desktop) do
    sqlite_catalog(fn sql -> query_rows(repo, query, sql) end)
  end

  def catalog(repo, query, :server) do
    with {:ok, columns} <-
           query_rows(
             repo,
             query,
             "SELECT table_name, column_name, data_type, is_nullable, COALESCE(column_default, '') FROM information_schema.columns WHERE table_schema = current_schema() AND table_name IN (#{@server_tables_sql}) ORDER BY table_name, ordinal_position"
           ),
         {:ok, indexes} <-
           query_rows(
             repo,
             query,
             "SELECT tablename, indexname, indexdef FROM pg_indexes WHERE schemaname = current_schema() AND tablename IN (#{@server_tables_sql}) ORDER BY tablename, indexname"
           ),
         {:ok, constraints} <-
           query_rows(
             repo,
             query,
             "SELECT relation.relname, constraint_row.conname, pg_get_constraintdef(constraint_row.oid) FROM pg_constraint AS constraint_row JOIN pg_class AS relation ON relation.oid = constraint_row.conrelid JOIN pg_namespace AS namespace ON namespace.oid = relation.relnamespace WHERE namespace.nspname = current_schema() AND relation.relname IN (#{@server_tables_sql}) ORDER BY relation.relname, constraint_row.conname"
           ),
         {:ok, migrations} <- migration_rows(repo, query) do
      column_details = postgres_column_details(columns)
      constraint_details = constraint_details(constraints)

      {:ok,
       %{
         tables: columns |> Enum.map(&hd/1) |> Enum.uniq(),
         columns: column_names(column_details),
         column_details: column_details,
         indexes: index_details(indexes),
         constraints: constraint_details,
         primary_keys: postgres_primary_keys(constraint_details),
         migration_versions: Enum.map(migrations, &hd/1)
       }}
    end
  end

  @doc "Reads the schema catalog from an open SQLite database."
  @spec sqlite_catalog((String.t() -> {:ok, [list()]} | {:error, term()})) ::
          {:ok, map()} | {:error, term()}
  def sqlite_catalog(fetch_rows) when is_function(fetch_rows, 1) do
    with {:ok, tables} <-
           fetch_rows.(
             "SELECT name, sql FROM sqlite_master WHERE type = 'table' AND name IN (#{@tables_sql}) ORDER BY name"
           ),
         {:ok, indexes} <-
           fetch_rows.(
             "SELECT tbl_name, name, COALESCE(sql, '') FROM sqlite_master WHERE type = 'index' AND tbl_name IN (#{@tables_sql}) ORDER BY tbl_name, name"
           ),
         {:ok, column_rows} <- sqlite_column_rows(fetch_rows),
         {:ok, migrations} <-
           fetch_rows.("SELECT version FROM schema_migrations ORDER BY version") do
      table_sql = Map.new(tables, fn [name, sql] -> {name, normalize_sql(sql)} end)
      column_details = sqlite_column_details(column_rows)

      constraints =
        for {table, sql} <- table_sql,
            name <- Map.keys(@required_constraints),
            String.contains?(sql, name) do
          %{table: table, name: name, definition: sql}
        end

      {:ok,
       %{
         tables: tables |> Enum.map(&hd/1) |> Enum.sort(),
         columns: column_names(column_details),
         column_details: column_details,
         indexes: index_details(indexes),
         constraints: constraints,
         primary_keys: sqlite_primary_keys(column_rows),
         migration_versions: Enum.map(migrations, &hd/1),
         table_sql: table_sql
       }}
    end
  end

  @doc "Validates a schema catalog against the required storage contract."
  @spec validate(map(), :desktop | :server, :current | :migration_source) ::
          :ok | {:error, term()}
  def validate(catalog, _target, :migration_source) do
    cond do
      not migration_source_tables?(catalog) -> {:error, :required_tables}
      catalog.migration_versions == [] -> {:error, :migration_ledger}
      true -> :ok
    end
  end

  def validate(catalog, target, :current) do
    with true <- required_tables?(catalog) || {:error, :required_tables},
         true <- required_columns?(catalog, target) || {:error, :required_columns},
         true <- column_contracts?(catalog, target) || {:error, :column_contracts},
         true <- primary_keys?(catalog) || {:error, :primary_keys},
         true <- required_indexes?(catalog) || {:error, :required_indexes},
         true <- required_constraints?(catalog) || {:error, :required_constraints},
         true <- current_migration?(catalog, target) || {:error, :migration_ledger} do
      :ok
    end
  end

  defp sqlite_column_rows(fetch_rows) do
    Enum.reduce_while(@tables, {:ok, %{}}, fn table, {:ok, rows_by_table} ->
      case fetch_rows.("PRAGMA table_info('#{table}')") do
        {:ok, rows} -> {:cont, {:ok, Map.put(rows_by_table, table, rows)}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp migration_rows(repo, query),
    do: query_rows(repo, query, "SELECT version FROM schema_migrations ORDER BY version")

  defp query_rows(repo, query, sql) do
    case query.(repo, sql, []) do
      {:ok, %{rows: rows}} when is_list(rows) -> {:ok, rows}
      _result -> {:error, :catalog_unavailable}
    end
  end

  defp postgres_column_details(rows) do
    Enum.reduce(rows, %{}, fn [table, name, type, nullable, default], tables ->
      detail = %{
        type: normalize_type(type),
        nullable: String.upcase(nullable) == "YES",
        default: normalize_sql(default)
      }

      Map.update(tables, table, %{name => detail}, &Map.put(&1, name, detail))
    end)
  end

  defp sqlite_column_details(rows_by_table) do
    Map.new(rows_by_table, fn {table, rows} ->
      details =
        Map.new(rows, fn [_position, name, type, not_null, default, _primary_key] ->
          {name,
           %{
             type: normalize_type(type),
             nullable: not_null != 1,
             default: normalize_sql(default)
           }}
        end)

      {table, details}
    end)
  end

  defp column_names(column_details) do
    Map.new(column_details, fn {table, details} -> {table, Map.keys(details)} end)
  end

  defp index_details(rows) do
    Enum.map(rows, fn [table, name, definition] ->
      %{table: table, name: name, definition: normalize_sql(definition)}
    end)
  end

  defp constraint_details(rows) do
    Enum.map(rows, fn [table, name, definition] ->
      %{table: table, name: name, definition: normalize_sql(definition)}
    end)
  end

  defp sqlite_primary_keys(rows_by_table) do
    Map.new(rows_by_table, fn {table, rows} ->
      keys =
        rows
        |> Enum.filter(&(Enum.at(&1, 5) > 0))
        |> Enum.sort_by(&Enum.at(&1, 5))
        |> Enum.map(&Enum.at(&1, 1))

      {table, keys}
    end)
  end

  defp postgres_primary_keys(constraints) do
    constraints
    |> Enum.filter(&String.starts_with?(String.upcase(&1.definition), "PRIMARY KEY"))
    |> Map.new(fn constraint ->
      {constraint.table, primary_key_columns(constraint.definition)}
    end)
  end

  defp primary_key_columns(definition) do
    case Regex.run(~r/^PRIMARY KEY\s*\((.+)\)$/i, definition, capture: :all_but_first) do
      [columns] ->
        columns
        |> String.split(",", trim: true)
        |> Enum.map(&(String.trim(&1) |> String.trim(~s("))))

      _other ->
        []
    end
  end

  defp required_tables?(catalog), do: Enum.all?(@tables, &(&1 in catalog.tables))

  defp migration_source_tables?(catalog),
    do: Enum.all?(@migration_source_tables, &(&1 in catalog.tables))

  defp required_columns?(catalog, target) do
    required_columns =
      if target == :server,
        do: Map.put(@required_columns, @server_history_table, @server_history_columns),
        else: @required_columns

    Enum.all?(required_columns, fn {table, required} ->
      actual = Map.get(catalog.columns, table, [])
      Enum.all?(required, &(&1 in actual))
    end)
  end

  defp column_contracts?(catalog, target) do
    Enum.all?(@column_types[target], fn {table, column_types} ->
      details = get_in(catalog, [:column_details, table]) || %{}

      Enum.all?(column_types, fn {column, allowed_types} ->
        column_contract?(table, column, allowed_types, Map.get(details, column))
      end)
    end)
  end

  defp column_contract?(table, column, allowed_types, %{
         type: type,
         nullable: nullable,
         default: default
       }) do
    expected_nullable = MapSet.member?(@nullable_columns, {table, column})

    type in allowed_types and nullable == expected_nullable and
      required_default?(table, column, default)
  end

  defp column_contract?(_table, _column, _allowed_types, _details), do: false

  defp required_default?(table, column, default) do
    case get_in(@required_defaults, [table, column]) do
      nil ->
        true

      alternatives ->
        normalized_default = String.downcase(default)

        Enum.any?(alternatives, fn alternative ->
          String.contains?(normalized_default, String.downcase(alternative))
        end)
    end
  end

  defp primary_keys?(catalog) do
    Enum.all?(@required_primary_keys, fn {table, expected} ->
      Map.get(catalog.primary_keys, table, []) == expected
    end)
  end

  defp required_indexes?(catalog) do
    Enum.all?(@required_indexes, fn {name, contract} ->
      catalog.indexes
      |> Enum.find(&(&1.name == name and &1.table == contract.table))
      |> definition_matches?(contract.tokens)
    end)
  end

  defp required_constraints?(catalog) do
    Enum.all?(@required_constraints, fn {name, contract} ->
      catalog.constraints
      |> Enum.find(&(&1.name == name and &1.table == contract.table))
      |> definition_matches?(contract.tokens)
    end)
  end

  defp definition_matches?(nil, _tokens), do: false

  defp definition_matches?(%{definition: definition}, tokens) do
    normalized = String.downcase(definition)
    Enum.all?(tokens, &String.contains?(normalized, String.downcase(&1)))
  end

  defp current_migration?(catalog, target) do
    required = @shared_migrations ++ Map.fetch!(@target_migrations, target)
    Enum.all?(required, &(&1 in catalog.migration_versions))
  end

  defp normalize_type(type), do: type |> to_string() |> String.downcase() |> String.trim()

  defp normalize_sql(nil), do: ""

  defp normalize_sql(sql) do
    sql
    |> to_string()
    |> String.split(~r/\s+/, trim: true)
    |> Enum.join(" ")
  end
end
