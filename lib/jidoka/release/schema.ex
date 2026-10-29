defmodule Jidoka.Release.Schema do
  @moduledoc false

  @desktop_migration 20_261_029_215_719

  @required_columns %{
    "jidoka_auth_tokens" => ~w(jti subject expires_at purpose extra_data created_at updated_at),
    "jido_persistence_records" => ~w(key value write_token),
    "jidoka_actor_events" =>
      ~w(id subject_type subject_id subject_version event_type event_version data metadata inserted_at),
    "jidoka_actors" =>
      ~w(id name description definition initial_state enabled activation stream_version definition_version definition_status inserted_at updated_at),
    "jidoka_messages" =>
      ~w(id session_id position role payload refs request_id run_id status occurred_at_ms inserted_at),
    "jidoka_onboarding_states" =>
      ~w(id phase agent_name started_at scan_completed_at connection_source connection_provider connection_model connection_verified_at completed_at inserted_at updated_at),
    "jidoka_provider_credentials" => ~w(provider encrypted_api_key inserted_at updated_at),
    "jidoka_settings" =>
      ~w(id scope_type scope_id key value schema_version updated_by inserted_at updated_at),
    "jidoka_sessions" =>
      ~w(id actor_id actor_stream_version actor_definition_version title status metadata last_message_at_ms closed_at inserted_at updated_at),
    "jidoka_users" =>
      ~w(id account_slot email hashed_password onboarding_completed_at inserted_at updated_at)
  }

  @column_types %{
    desktop: %{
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
      "jidoka_actor_events" => %{
        "id" => ["integer"],
        "subject_type" => ["varchar"],
        "subject_id" => ["varchar"],
        "subject_version" => ["integer"],
        "event_type" => ["varchar"],
        "event_version" => ["integer"],
        "data" => ["text"],
        "metadata" => ["text"],
        "inserted_at" => ["text"]
      },
      "jidoka_actors" => %{
        "id" => ["varchar"],
        "name" => ["varchar"],
        "description" => ["text"],
        "definition" => ["text"],
        "initial_state" => ["text"],
        "enabled" => ["integer"],
        "activation" => ["varchar"],
        "stream_version" => ["integer"],
        "definition_version" => ["integer"],
        "definition_status" => ["varchar"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_messages" => %{
        "id" => ["varchar"],
        "session_id" => ["varchar"],
        "position" => ["integer"],
        "role" => ["varchar"],
        "payload" => ["text"],
        "refs" => ["text"],
        "request_id" => ["varchar"],
        "run_id" => ["varchar"],
        "status" => ["varchar"],
        "occurred_at_ms" => ["integer"],
        "inserted_at" => ["text"]
      },
      "jidoka_onboarding_states" => %{
        "id" => ["varchar"],
        "phase" => ["varchar"],
        "agent_name" => ["varchar"],
        "started_at" => ["text"],
        "scan_completed_at" => ["text"],
        "connection_source" => ["varchar"],
        "connection_provider" => ["varchar"],
        "connection_model" => ["varchar"],
        "connection_verified_at" => ["text"],
        "completed_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_provider_credentials" => %{
        "provider" => ["varchar"],
        "encrypted_api_key" => ["blob"],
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
      "jidoka_sessions" => %{
        "id" => ["varchar"],
        "actor_id" => ["varchar"],
        "actor_stream_version" => ["integer"],
        "actor_definition_version" => ["integer"],
        "title" => ["text"],
        "status" => ["varchar"],
        "metadata" => ["text"],
        "last_message_at_ms" => ["integer"],
        "closed_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_users" => %{
        "id" => ["varchar"],
        "account_slot" => ["varchar"],
        "email" => ["citext"],
        "hashed_password" => ["text"],
        "onboarding_completed_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      }
    },
    server: %{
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
      "jidoka_actor_events" => %{
        "id" => ["bigint"],
        "subject_type" => ["character varying"],
        "subject_id" => ["character varying"],
        "subject_version" => ["integer"],
        "event_type" => ["character varying"],
        "event_version" => ["integer"],
        "data" => ["jsonb"],
        "metadata" => ["jsonb"],
        "inserted_at" => ["timestamp without time zone"]
      },
      "jidoka_actors" => %{
        "id" => ["character varying"],
        "name" => ["character varying"],
        "description" => ["text"],
        "definition" => ["jsonb"],
        "initial_state" => ["jsonb"],
        "enabled" => ["boolean"],
        "activation" => ["character varying"],
        "stream_version" => ["integer"],
        "definition_version" => ["integer"],
        "definition_status" => ["character varying"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_messages" => %{
        "id" => ["character varying"],
        "session_id" => ["character varying"],
        "position" => ["integer"],
        "role" => ["character varying"],
        "payload" => ["jsonb"],
        "refs" => ["jsonb"],
        "request_id" => ["character varying"],
        "run_id" => ["character varying"],
        "status" => ["character varying"],
        "occurred_at_ms" => ["bigint"],
        "inserted_at" => ["timestamp without time zone"]
      },
      "jidoka_onboarding_states" => %{
        "id" => ["character varying"],
        "phase" => ["character varying"],
        "agent_name" => ["character varying"],
        "started_at" => ["timestamp without time zone"],
        "scan_completed_at" => ["timestamp without time zone"],
        "connection_source" => ["character varying"],
        "connection_provider" => ["character varying"],
        "connection_model" => ["character varying"],
        "connection_verified_at" => ["timestamp without time zone"],
        "completed_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_provider_credentials" => %{
        "provider" => ["character varying"],
        "encrypted_api_key" => ["bytea"],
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
      "jidoka_sessions" => %{
        "id" => ["character varying"],
        "actor_id" => ["character varying"],
        "actor_stream_version" => ["integer"],
        "actor_definition_version" => ["integer"],
        "title" => ["text"],
        "status" => ["character varying"],
        "metadata" => ["jsonb"],
        "last_message_at_ms" => ["bigint"],
        "closed_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_users" => %{
        "id" => ["character varying"],
        "account_slot" => ["character varying"],
        "email" => ["user-defined"],
        "hashed_password" => ["text"],
        "onboarding_completed_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      }
    }
  }

  @required_defaults %{
    "jidoka_actor_events" => %{
      "event_version" => ["1"],
      "metadata" => ["{}"]
    },
    "jidoka_actors" => %{
      "description" => ["''"],
      "initial_state" => ["{}"],
      "enabled" => ["false", "0"],
      "activation" => ["lazy"],
      "stream_version" => ["1"],
      "definition_version" => ["1"],
      "definition_status" => ["ready"]
    },
    "jidoka_messages" => %{
      "refs" => ["{}"]
    },
    "jidoka_onboarding_states" => %{
      "id" => ["global"],
      "phase" => ["welcome"],
      "agent_name" => ["jido"]
    },
    "jidoka_settings" => %{
      "schema_version" => ["1"]
    },
    "jidoka_sessions" => %{
      "title" => ["New conversation"],
      "status" => ["open"],
      "metadata" => ["{}"],
      "last_message_at_ms" => ["0"]
    },
    "jidoka_users" => %{
      "account_slot" => ["owner"]
    }
  }

  @nullable_columns MapSet.new([
                      {"jidoka_onboarding_states", "started_at"},
                      {"jidoka_onboarding_states", "scan_completed_at"},
                      {"jidoka_onboarding_states", "connection_source"},
                      {"jidoka_onboarding_states", "connection_provider"},
                      {"jidoka_onboarding_states", "connection_model"},
                      {"jidoka_onboarding_states", "connection_verified_at"},
                      {"jidoka_onboarding_states", "completed_at"},
                      {"jidoka_sessions", "closed_at"},
                      {"jidoka_settings", "updated_by"},
                      {"jidoka_users", "onboarding_completed_at"}
                    ])

  @required_primary_keys %{
    "jidoka_auth_tokens" => ["jti"],
    "jido_persistence_records" => ["key"],
    "jidoka_actor_events" => ["id"],
    "jidoka_actors" => ["id"],
    "jidoka_messages" => ["id"],
    "jidoka_onboarding_states" => ["id"],
    "jidoka_provider_credentials" => ["provider"],
    "jidoka_settings" => ["id"],
    "jidoka_sessions" => ["id"],
    "jidoka_users" => ["id"]
  }

  @required_indexes %{
    "jidoka_actor_events_event_type_index" => %{
      table: "jidoka_actor_events",
      tokens: ["event_type"]
    },
    "jidoka_actor_events_subject_version_index" => %{
      table: "jidoka_actor_events",
      tokens: ["unique", "subject_type", "subject_id", "subject_version"]
    },
    "jidoka_actors_enabled_activation_index" => %{
      table: "jidoka_actors",
      tokens: ["enabled", "activation"]
    },
    "jidoka_messages_session_position_index" => %{
      table: "jidoka_messages",
      tokens: ["unique", "session_id", "position"]
    },
    "jidoka_messages_session_request_index" => %{
      table: "jidoka_messages",
      tokens: ["session_id", "request_id"]
    },
    "jidoka_settings_unique_scope_key_index" => %{
      table: "jidoka_settings",
      tokens: ["unique", "scope_type", "scope_id", "key"]
    },
    "jidoka_sessions_actor_activity_index" => %{
      table: "jidoka_sessions",
      tokens: ["actor_id", "updated_at"]
    },
    "jidoka_sessions_actor_definition_index" => %{
      table: "jidoka_sessions",
      tokens: ["actor_id", "actor_definition_version"]
    },
    "jidoka_users_single_account_index" => %{
      table: "jidoka_users",
      tokens: ["unique", "account_slot"]
    },
    "jidoka_users_unique_email_index" => %{
      table: "jidoka_users",
      tokens: ["unique", "email"]
    }
  }

  @required_constraints %{
    "jidoka_actors_activation" => %{
      table: "jidoka_actors",
      tokens: ["activation", "eager", "lazy"]
    },
    "jidoka_actors_definition_status" => %{
      table: "jidoka_actors",
      tokens: ["definition_status", "ready", "reset_pending"]
    },
    "jidoka_actors_definition_version_positive" => %{
      table: "jidoka_actors",
      tokens: ["definition_version", "> 0"]
    },
    "jidoka_actors_pending_disabled" => %{
      table: "jidoka_actors",
      tokens: ["definition_status", "reset_pending", "enabled", "false"]
    },
    "jidoka_actors_stream_version_positive" => %{
      table: "jidoka_actors",
      tokens: ["stream_version", "> 0"]
    },
    "jidoka_messages_occurred_at_nonnegative" => %{
      table: "jidoka_messages",
      tokens: ["occurred_at_ms", ">= 0"]
    },
    "jidoka_messages_position_nonnegative" => %{
      table: "jidoka_messages",
      tokens: ["position", ">= 0"]
    },
    "jidoka_messages_role" => %{
      table: "jidoka_messages",
      tokens: ["role", "system", "user", "assistant", "tool"]
    },
    "jidoka_messages_status" => %{
      table: "jidoka_messages",
      tokens: ["status", "completed", "blocked", "failed"]
    },
    "jidoka_onboarding_states_connection_complete" => %{
      table: "jidoka_onboarding_states",
      tokens: [
        "connection_source",
        "connection_provider",
        "connection_model",
        "is null",
        "is not null"
      ]
    },
    "jidoka_onboarding_states_connection_source" => %{
      table: "jidoka_onboarding_states",
      tokens: ["connection_source", "environment", "stored", "local"]
    },
    "jidoka_onboarding_states_global_id" => %{
      table: "jidoka_onboarding_states",
      tokens: ["id", "global"]
    },
    "jidoka_onboarding_states_phase" => %{
      table: "jidoka_onboarding_states",
      tokens: [
        "phase",
        "welcome",
        "owner_required",
        "connection_required",
        "provisioning",
        "complete"
      ]
    },
    "jidoka_settings_schema_version_positive" => %{
      table: "jidoka_settings",
      tokens: ["schema_version", "> 0"]
    },
    "jidoka_settings_scope_type" => %{
      table: "jidoka_settings",
      tokens: ["scope_type", "system", "user"]
    },
    "jidoka_sessions_last_message_at_nonnegative" => %{
      table: "jidoka_sessions",
      tokens: ["last_message_at_ms", ">= 0"]
    },
    "jidoka_sessions_actor_definition_version_positive" => %{
      table: "jidoka_sessions",
      tokens: ["actor_definition_version", "> 0"]
    },
    "jidoka_sessions_actor_stream_version_positive" => %{
      table: "jidoka_sessions",
      tokens: ["actor_stream_version", "> 0"]
    },
    "jidoka_sessions_closed_at_status" => %{
      table: "jidoka_sessions",
      tokens: ["status", "open", "closed", "closed_at", "is null", "is not null"]
    },
    "jidoka_sessions_status" => %{
      table: "jidoka_sessions",
      tokens: ["status", "open", "closed"]
    }
  }

  @tables @required_columns |> Map.keys() |> Enum.sort()
  @tables_sql @tables |> Enum.map_join(", ", &"'#{&1}'")
  @migration_source_tables ~w(jido_persistence_records jidoka_actor_events jidoka_actors)

  @spec check(module(), function(), :desktop | :server) :: :ok | {:error, term()}
  def check(repo, query, target) do
    with {:ok, catalog} <- catalog(repo, query, target),
         :ok <- validate(catalog, target, :current) do
      :ok
    else
      {:error, reason} -> {:error, {:schema_check_failed, {:catalog, reason}}}
    end
  end

  @spec catalog(module(), function(), :desktop | :server) :: {:ok, map()} | {:error, term()}
  def catalog(repo, query, :desktop) do
    sqlite_catalog(fn sql -> query_rows(repo, query, sql) end)
  end

  def catalog(repo, query, :server) do
    with {:ok, columns} <-
           query_rows(
             repo,
             query,
             "SELECT table_name, column_name, data_type, is_nullable, COALESCE(column_default, '') FROM information_schema.columns WHERE table_schema = current_schema() AND table_name IN (#{@tables_sql}) ORDER BY table_name, ordinal_position"
           ),
         {:ok, indexes} <-
           query_rows(
             repo,
             query,
             "SELECT tablename, indexname, indexdef FROM pg_indexes WHERE schemaname = current_schema() AND tablename IN (#{@tables_sql}) ORDER BY tablename, indexname"
           ),
         {:ok, constraints} <-
           query_rows(
             repo,
             query,
             "SELECT relation.relname, constraint_row.conname, pg_get_constraintdef(constraint_row.oid) FROM pg_constraint AS constraint_row JOIN pg_class AS relation ON relation.oid = constraint_row.conrelid JOIN pg_namespace AS namespace ON namespace.oid = relation.relnamespace WHERE namespace.nspname = current_schema() AND relation.relname IN (#{@tables_sql}) ORDER BY relation.relname, constraint_row.conname"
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
         true <- required_columns?(catalog) || {:error, :required_columns},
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

  defp required_columns?(catalog) do
    Enum.all?(@required_columns, fn {table, required} ->
      actual = Map.get(catalog.columns, table, [])
      Enum.all?(required, &(&1 in actual))
    end)
  end

  defp column_contracts?(catalog, target) do
    Enum.all?(@column_types[target], fn {table, column_types} ->
      details = get_in(catalog, [:column_details, table]) || %{}

      Enum.all?(column_types, fn {column, allowed_types} ->
        case Map.get(details, column) do
          %{type: type, nullable: nullable, default: default} ->
            expected_nullable = MapSet.member?(@nullable_columns, {table, column})

            type in allowed_types and nullable == expected_nullable and
              required_default?(table, column, default)

          _other ->
            false
        end
      end)
    end)
  end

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

  defp current_migration?(catalog, :desktop),
    do: @desktop_migration in catalog.migration_versions

  defp current_migration?(catalog, :server), do: catalog.migration_versions != []

  defp normalize_type(type), do: type |> to_string() |> String.downcase() |> String.trim()

  defp normalize_sql(nil), do: ""

  defp normalize_sql(sql) do
    sql
    |> to_string()
    |> String.split(~r/\s+/, trim: true)
    |> Enum.join(" ")
  end
end
