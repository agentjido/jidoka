defmodule JidokaTest.ActorEctoSchema do
  @moduledoc false

  @actor_columns [
    {:id, :string, false, nil},
    {:name, :string, false, nil},
    {:description, :string, false, ""},
    {:definition, :map, false, nil},
    {:initial_state, :map, false, %{}},
    {:enabled, :boolean, false, false},
    {:activation, {:parameterized, Ecto.Enum}, false, :lazy},
    {:stream_version, :integer, false, 1},
    {:definition_version, :integer, false, 1},
    {:definition_status, {:parameterized, Ecto.Enum}, false, :ready},
    {:inserted_at, :utc_datetime_usec, false, nil},
    {:updated_at, :utc_datetime_usec, false, nil}
  ]

  @event_columns [
    {:id, :id, false, nil},
    {:subject_type, :string, false, nil},
    {:subject_id, :string, false, nil},
    {:subject_version, :integer, false, nil},
    {:event_type, :string, false, nil},
    {:event_version, :integer, false, 1},
    {:data, :map, false, nil},
    {:metadata, :map, false, %{}},
    {:inserted_at, :utc_datetime_usec, false, nil}
  ]

  def actor_columns, do: @actor_columns
  def event_columns, do: @event_columns

  def postgres_columns do
    %{
      "jido_persistence_records" => [
        {"key", "bytea", nil, false, nil},
        {"value", "bytea", nil, false, nil},
        {"write_token", "bytea", nil, false, nil}
      ],
      "jidoka_actor_events" => [
        {"id", "bigint", nil, false, :sequence},
        {"subject_type", "character varying", 255, false, nil},
        {"subject_id", "character varying", 255, false, nil},
        {"subject_version", "integer", nil, false, nil},
        {"event_type", "character varying", 255, false, nil},
        {"event_version", "integer", nil, false, "1"},
        {"data", "jsonb", nil, false, nil},
        {"metadata", "jsonb", nil, false, :empty_map},
        {"inserted_at", "timestamp without time zone", nil, false, nil}
      ],
      "jidoka_actors" => [
        {"id", "character varying", 255, false, nil},
        {"name", "character varying", 255, false, nil},
        {"description", "text", nil, false, :empty_string},
        {"definition", "jsonb", nil, false, nil},
        {"initial_state", "jsonb", nil, false, :empty_map},
        {"enabled", "boolean", nil, false, "false"},
        {"activation", "character varying", 255, false, :lazy},
        {"stream_version", "integer", nil, false, "1"},
        {"definition_version", "integer", nil, false, "1"},
        {"definition_status", "character varying", 255, false, :ready},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil}
      ],
      "jidoka_messages" => [
        {"id", "character varying", 255, false, nil},
        {"session_id", "character varying", 255, false, nil},
        {"position", "integer", nil, false, nil},
        {"role", "character varying", 255, false, nil},
        {"payload", "jsonb", nil, false, nil},
        {"refs", "jsonb", nil, false, :empty_map},
        {"request_id", "character varying", 255, false, nil},
        {"run_id", "character varying", 255, false, nil},
        {"status", "character varying", 255, false, nil},
        {"occurred_at_ms", "bigint", nil, false, nil},
        {"inserted_at", "timestamp without time zone", nil, false, nil}
      ],
      "jidoka_onboarding_states" => [
        {"id", "character varying", 32, false, :global},
        {"phase", "character varying", 32, false, :welcome},
        {"agent_name", "character varying", 200, false, :jido},
        {"started_at", "timestamp without time zone", nil, true, nil},
        {"scan_completed_at", "timestamp without time zone", nil, true, nil},
        {"connection_source", "character varying", 32, true, nil},
        {"connection_provider", "character varying", 255, true, nil},
        {"connection_model", "character varying", 512, true, nil},
        {"connection_verified_at", "timestamp without time zone", nil, true, nil},
        {"completed_at", "timestamp without time zone", nil, true, nil},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil}
      ],
      "jidoka_provider_credentials" => [
        {"provider", "character varying", 255, false, nil},
        {"inserted_at", "timestamp without time zone", nil, false, :utc_now},
        {"updated_at", "timestamp without time zone", nil, false, :utc_now},
        {"encrypted_api_key", "bytea", nil, false, nil}
      ],
      "jidoka_settings" => [
        {"id", "character varying", 36, false, nil},
        {"scope_type", "character varying", 32, false, nil},
        {"scope_id", "character varying", 255, false, nil},
        {"key", "character varying", 255, false, nil},
        {"value", "jsonb", nil, false, nil},
        {"schema_version", "bigint", nil, false, "1"},
        {"updated_by", "character varying", 255, true, nil},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil}
      ],
      "jidoka_sessions" => [
        {"id", "character varying", 255, false, nil},
        {"actor_id", "character varying", 255, false, nil},
        {"title", "text", nil, false, :new_conversation},
        {"status", "character varying", 255, false, :open},
        {"metadata", "jsonb", nil, false, :empty_map},
        {"last_message_at_ms", "bigint", nil, false, "0"},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil},
        {"actor_stream_version", "integer", nil, false, nil},
        {"actor_definition_version", "integer", nil, false, nil},
        {"closed_at", "timestamp without time zone", nil, true, nil}
      ]
    }
  end

  def index_columns do
    %{
      "jido_persistence_records_pkey" => ["key"],
      "jidoka_actor_events_event_type_index" => ["event_type"],
      "jidoka_actor_events_pkey" => ["id"],
      "jidoka_actor_events_subject_version_index" => [
        "subject_type",
        "subject_id",
        "subject_version"
      ],
      "jidoka_actors_enabled_activation_index" => ["enabled", "activation"],
      "jidoka_actors_pkey" => ["id"],
      "jidoka_messages_pkey" => ["id"],
      "jidoka_messages_session_position_index" => ["session_id", "position"],
      "jidoka_messages_session_request_index" => ["session_id", "request_id"],
      "jidoka_onboarding_states_pkey" => ["id"],
      "jidoka_provider_credentials_pkey" => ["provider"],
      "jidoka_settings_pkey" => ["id"],
      "jidoka_settings_unique_scope_key_index" => ["scope_type", "scope_id", "key"],
      "jidoka_sessions_actor_activity_index" => ["actor_id", "updated_at"],
      "jidoka_sessions_actor_definition_index" => ["actor_id", "actor_definition_version"],
      "jidoka_sessions_pkey" => ["id"]
    }
  end

  def sqlite_columns do
    %{
      "jido_persistence_records" => [
        {"key", "BLOB", true, nil, true},
        {"value", "BLOB", true, nil, false},
        {"write_token", "BLOB", true, nil, false}
      ],
      "jidoka_actor_events" => [
        {"id", "INTEGER", true, nil, true},
        {"subject_type", "VARCHAR", true, nil, false},
        {"subject_id", "VARCHAR", true, nil, false},
        {"subject_version", "INTEGER", true, nil, false},
        {"event_type", "VARCHAR", true, nil, false},
        {"event_version", "INTEGER", true, "1", false},
        {"data", "TEXT", true, nil, false},
        {"metadata", "TEXT", true, "'{}'", false},
        {"inserted_at", "TEXT", true, nil, false}
      ],
      "jidoka_actors" => [
        {"id", "VARCHAR", true, nil, true},
        {"name", "VARCHAR", true, nil, false},
        {"description", "TEXT", true, "''", false},
        {"definition", "TEXT", true, nil, false},
        {"initial_state", "TEXT", true, "'{}'", false},
        {"enabled", "INTEGER", true, "false", false},
        {"activation", "VARCHAR", true, "'lazy'", false},
        {"stream_version", "INTEGER", true, "1", false},
        {"definition_version", "INTEGER", true, "1", false},
        {"definition_status", "VARCHAR", true, "'ready'", false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false}
      ],
      "jidoka_messages" => [
        {"id", "VARCHAR", true, nil, true},
        {"session_id", "VARCHAR", true, nil, false},
        {"position", "INTEGER", true, nil, false},
        {"role", "VARCHAR", true, nil, false},
        {"payload", "TEXT", true, nil, false},
        {"refs", "TEXT", true, "'{}'", false},
        {"request_id", "VARCHAR", true, nil, false},
        {"run_id", "VARCHAR", true, nil, false},
        {"status", "VARCHAR", true, nil, false},
        {"occurred_at_ms", "INTEGER", true, nil, false},
        {"inserted_at", "TEXT", true, nil, false}
      ],
      "jidoka_onboarding_states" => [
        {"id", "VARCHAR", true, "'global'", true},
        {"phase", "VARCHAR", true, "'welcome'", false},
        {"agent_name", "VARCHAR", true, "'Jido'", false},
        {"started_at", "TEXT", false, nil, false},
        {"scan_completed_at", "TEXT", false, nil, false},
        {"connection_source", "VARCHAR", false, nil, false},
        {"connection_provider", "VARCHAR", false, nil, false},
        {"connection_model", "VARCHAR", false, nil, false},
        {"connection_verified_at", "TEXT", false, nil, false},
        {"completed_at", "TEXT", false, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false}
      ],
      "jidoka_provider_credentials" => [
        {"encrypted_api_key", "BLOB", true, nil, false},
        {"updated_at", "TEXT", true, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"provider", "VARCHAR", true, nil, true}
      ],
      "jidoka_settings" => [
        {"updated_at", "TEXT", true, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_by", "VARCHAR", false, nil, false},
        {"schema_version", "INTEGER", true, "1", false},
        {"value", "TEXT", true, nil, false},
        {"key", "VARCHAR", true, nil, false},
        {"scope_id", "VARCHAR", true, nil, false},
        {"scope_type", "VARCHAR", true, nil, false},
        {"id", "VARCHAR", true, nil, true}
      ],
      "jidoka_sessions" => [
        {"id", "VARCHAR", true, nil, true},
        {"actor_id", "VARCHAR", true, nil, false},
        {"actor_stream_version", "INTEGER", true, "1", false},
        {"actor_definition_version", "INTEGER", true, "1", false},
        {"title", "TEXT", true, "'New conversation'", false},
        {"status", "VARCHAR", true, "'open'", false},
        {"metadata", "TEXT", true, "'{}'", false},
        {"last_message_at_ms", "INTEGER", true, "0", false},
        {"closed_at", "TEXT", false, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false}
      ]
    }
  end
end
