defmodule JidokaTest.AgentEctoSchema do
  @moduledoc false

  @agent_columns [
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

  def agent_columns, do: @agent_columns
  def event_columns, do: @event_columns

  def postgres_columns do
    %{
      "jido_persistence_records" => [
        {"key", "bytea", nil, false, nil},
        {"value", "bytea", nil, false, nil},
        {"write_token", "bytea", nil, false, nil}
      ],
      "jidoka_agent_deletions" => [
        {"agent_id", "character varying", 64, false, nil},
        {"state", "character varying", 255, false, :blocking},
        {"definition_fingerprint", "character varying", 64, false, nil},
        {"last_stream_version", "integer", nil, false, nil},
        {"last_definition_version", "integer", nil, false, nil},
        {"runtime_deleted_at", "timestamp without time zone", nil, true, nil},
        {"deleted_at", "timestamp without time zone", nil, true, nil},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil}
      ],
      "jidoka_agent_events" => [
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
      "jidoka_agent_operations" => [
        {"id", "character varying", 36, false, nil},
        {"agent_id", "character varying", 64, false, nil},
        {"idempotency_key", "character varying", 255, false, nil},
        {"signal", "jsonb", nil, false, nil},
        {"state", "character varying", 255, false, "'pending'::character varying"},
        {"result_status", "character varying", 255, true, nil},
        {"result", "jsonb", nil, true, nil},
        {"completed_at_ms", "bigint", nil, true, nil},
        {"acknowledged_at", "timestamp without time zone", nil, true, nil},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil}
      ],
      "jidoka_background_runs" => [
        {"id", "character varying", 36, false, nil},
        {"agent_id", "character varying", 64, false, nil},
        {"idempotency_key", "character varying", 255, false, nil},
        {"workflow_kind", "character varying", 255, false, nil},
        {"input", "jsonb", nil, false, nil},
        {"state", "character varying", 255, false, "'pending'::character varying"},
        {"jido_run_id", "character varying", 255, false, nil},
        {"next_wake_at_ms", "bigint", nil, true, nil},
        {"outcome", "jsonb", nil, true, nil},
        {"failure", "jsonb", nil, true, nil},
        {"published_at", "timestamp without time zone", nil, true, nil},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil}
      ],
      "jidoka_agent_provisioning" => [
        {"agent_id", "character varying", 64, false, nil},
        {"definition_fingerprint", "character varying", 64, false, nil},
        {"status", "character varying", 255, false, "'pending'::character varying"},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil}
      ],
      "jidoka_agent_schedules" => [
        {"id", "character varying", 255, false, nil},
        {"agent_id", "character varying", 255, false, nil},
        {"kind", "character varying", 255, false, nil},
        {"job_key", "character varying", 255, false, nil},
        {"job_data", "bytea", nil, false, nil},
        {"scope_data", "bytea", nil, false, nil},
        {"cron_expression", "text", nil, true, nil},
        {"timezone", "character varying", 255, false, "'Etc/UTC'::character varying"},
        {"generation", "integer", nil, true, nil},
        {"signal", "jsonb", nil, false, nil},
        {"misfire_policy", "character varying", 255, false, "'fire_once'::character varying"},
        {"next_occurrence_at", "timestamp without time zone", nil, true, nil},
        {"lease_id", "character varying", 255, true, nil},
        {"lease_owner", "character varying", 255, true, nil},
        {"lease_expires_at", "timestamp without time zone", nil, true, nil},
        {"attempt_count", "integer", nil, false, "0"},
        {"last_occurrence_id", "character varying", 255, true, nil},
        {"last_scheduled_at", "timestamp without time zone", nil, true, nil},
        {"last_delivered_at", "timestamp without time zone", nil, true, nil},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil},
        {"delivery_status", "character varying", 255, false, :active},
        {"last_failure_code", "character varying", 255, true, nil},
        {"last_failed_at", "timestamp without time zone", nil, true, nil}
      ],
      "jidoka_agents" => [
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
      "jidoka_provider_credentials" => [
        {"provider", "character varying", 255, false, nil},
        {"inserted_at", "timestamp without time zone", nil, false, :utc_now},
        {"updated_at", "timestamp without time zone", nil, false, :utc_now},
        {"encrypted_api_key", "bytea", nil, false, nil}
      ],
      "jidoka_run_approvals" => [
        {"run_id", "character varying", 36, false, nil},
        {"prompt", "text", nil, false, nil},
        {"details", "jsonb", nil, false, nil},
        {"state", "character varying", 255, false, "'pending'::character varying"},
        {"decision_key", "character varying", 255, true, nil},
        {"decision", "character varying", 255, true, nil},
        {"decision_data", "jsonb", nil, true, nil},
        {"decided_at", "timestamp without time zone", nil, true, nil},
        {"signalled_at", "timestamp without time zone", nil, true, nil},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil}
      ],
      "jidoka_storage_credentials" => [
        {"name", "character varying", 255, false, nil},
        {"encrypted_access_key_id", "bytea", nil, false, nil},
        {"encrypted_secret_access_key", "bytea", nil, false, nil},
        {"encrypted_session_token", "bytea", nil, true, nil},
        {"inserted_at", "timestamp without time zone", nil, false, :utc_now},
        {"updated_at", "timestamp without time zone", nil, false, :utc_now}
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
      "jidoka_session_requests" => [
        {"id", "character varying", 36, false, nil},
        {"session_id", "character varying", 255, false, nil},
        {"agent_id", "character varying", 64, false, nil},
        {"idempotency_key", "character varying", 255, false, nil},
        {"input", "text", nil, false, nil},
        {"stream", "boolean", nil, false, "false"},
        {"input_visibility", "character varying", 255, false, "'visible'::character varying"},
        {"caller_context", "jsonb", nil, false, nil},
        {"state", "character varying", 255, false, "'pending'::character varying"},
        {"operation_id", "character varying", 36, true, nil},
        {"response", "jsonb", nil, true, nil},
        {"failure_code", "character varying", 255, true, nil},
        {"failure_details", "jsonb", nil, false, nil},
        {"published_at", "timestamp without time zone", nil, true, nil},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil},
        {"acknowledged_at", "timestamp without time zone", nil, true, nil},
        {"handoff", "character varying", 255, false, "'session'::character varying"}
      ],
      "jidoka_sessions" => [
        {"id", "character varying", 255, false, nil},
        {"agent_id", "character varying", 255, false, nil},
        {"title", "text", nil, false, :new_conversation},
        {"status", "character varying", 255, false, :open},
        {"metadata", "jsonb", nil, false, :empty_map},
        {"last_message_at_ms", "bigint", nil, false, "0"},
        {"inserted_at", "timestamp without time zone", nil, false, nil},
        {"updated_at", "timestamp without time zone", nil, false, nil},
        {"agent_stream_version", "integer", nil, false, nil},
        {"agent_definition_version", "integer", nil, false, nil},
        {"closed_at", "timestamp without time zone", nil, true, nil}
      ]
    }
  end

  def index_columns do
    %{
      "jido_persistence_records_pkey" => ["key"],
      "jidoka_agent_deletions_pkey" => ["agent_id"],
      "jidoka_agent_events_event_type_index" => ["event_type"],
      "jidoka_agent_events_pkey" => ["id"],
      "jidoka_agent_events_subject_version_index" => [
        "subject_type",
        "subject_id",
        "subject_version"
      ],
      "jidoka_agent_operations_agent_idempotency_index" => ["agent_id", "idempotency_key"],
      "jidoka_agent_operations_agent_state_index" => ["agent_id", "state"],
      "jidoka_agent_operations_pkey" => ["id"],
      "jidoka_background_runs_agent_idempotency_index" => ["agent_id", "idempotency_key"],
      "jidoka_background_runs_jido_run_id_index" => ["jido_run_id"],
      "jidoka_background_runs_pkey" => ["id"],
      "jidoka_background_runs_recovery_index" => ["state", "inserted_at"],
      "jidoka_agent_provisioning_pkey" => ["agent_id"],
      "jidoka_agent_schedules_agent_job_index" => ["agent_id", "job_key"],
      "jidoka_agent_schedules_due_index" => ["next_occurrence_at", "lease_expires_at"],
      "jidoka_agent_schedules_lease_index" => ["lease_id"],
      "jidoka_agent_schedules_pkey" => ["id"],
      "jidoka_agents_enabled_activation_index" => ["enabled", "activation"],
      "jidoka_agents_pkey" => ["id"],
      "jidoka_messages_pkey" => ["id"],
      "jidoka_messages_session_position_index" => ["session_id", "position"],
      "jidoka_messages_session_request_index" => ["session_id", "request_id"],
      "jidoka_provider_credentials_pkey" => ["provider"],
      "jidoka_run_approvals_decision_key_index" => ["decision_key"],
      "jidoka_run_approvals_pkey" => ["run_id"],
      "jidoka_run_approvals_state_index" => ["state", "inserted_at"],
      "jidoka_storage_credentials_pkey" => ["name"],
      "jidoka_settings_pkey" => ["id"],
      "jidoka_settings_unique_scope_key_index" => ["scope_type", "scope_id", "key"],
      "jidoka_session_requests_idempotency_index" => ["session_id", "idempotency_key"],
      "jidoka_session_requests_operation_index" => ["operation_id"],
      "jidoka_session_requests_pkey" => ["id"],
      "jidoka_session_requests_recovery_index" => ["state", "inserted_at"],
      "jidoka_sessions_agent_activity_index" => ["agent_id", "updated_at"],
      "jidoka_sessions_agent_definition_index" => ["agent_id", "agent_definition_version"],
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
      "jidoka_agent_deletions" => [
        {"agent_id", "VARCHAR", true, nil, true},
        {"state", "VARCHAR", true, "'blocking'", false},
        {"definition_fingerprint", "VARCHAR", true, nil, false},
        {"last_stream_version", "INTEGER", true, nil, false},
        {"last_definition_version", "INTEGER", true, nil, false},
        {"runtime_deleted_at", "TEXT", false, nil, false},
        {"deleted_at", "TEXT", false, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false}
      ],
      "jidoka_agent_events" => [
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
      "jidoka_agent_operations" => [
        {"id", "VARCHAR", true, nil, true},
        {"agent_id", "VARCHAR", true, nil, false},
        {"idempotency_key", "VARCHAR", true, nil, false},
        {"signal", "TEXT", true, nil, false},
        {"state", "VARCHAR", true, "'pending'", false},
        {"result_status", "VARCHAR", false, nil, false},
        {"result", "TEXT", false, nil, false},
        {"completed_at_ms", "INTEGER", false, nil, false},
        {"acknowledged_at", "TEXT", false, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false}
      ],
      "jidoka_background_runs" => [
        {"id", "VARCHAR", true, nil, true},
        {"agent_id", "VARCHAR", true, nil, false},
        {"idempotency_key", "VARCHAR", true, nil, false},
        {"workflow_kind", "VARCHAR", true, nil, false},
        {"input", "TEXT", true, nil, false},
        {"state", "VARCHAR", true, "'pending'", false},
        {"jido_run_id", "VARCHAR", true, nil, false},
        {"next_wake_at_ms", "INTEGER", false, nil, false},
        {"outcome", "TEXT", false, nil, false},
        {"failure", "TEXT", false, nil, false},
        {"published_at", "TEXT", false, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false}
      ],
      "jidoka_agent_provisioning" => [
        {"agent_id", "VARCHAR", true, nil, true},
        {"definition_fingerprint", "VARCHAR", true, nil, false},
        {"status", "VARCHAR", true, "'pending'", false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false}
      ],
      "jidoka_agent_schedules" => [
        {"id", "VARCHAR", true, nil, true},
        {"agent_id", "VARCHAR", true, nil, false},
        {"kind", "VARCHAR", true, nil, false},
        {"job_key", "VARCHAR", true, nil, false},
        {"job_data", "BLOB", true, nil, false},
        {"scope_data", "BLOB", true, nil, false},
        {"cron_expression", "TEXT", false, nil, false},
        {"timezone", "VARCHAR", true, nil, false},
        {"generation", "INTEGER", false, nil, false},
        {"signal", "TEXT", true, nil, false},
        {"misfire_policy", "VARCHAR", true, "'fire_once'", false},
        {"delivery_status", "VARCHAR", true, "'active'", false},
        {"next_occurrence_at", "TEXT", false, nil, false},
        {"lease_id", "VARCHAR", false, nil, false},
        {"lease_owner", "VARCHAR", false, nil, false},
        {"lease_expires_at", "TEXT", false, nil, false},
        {"attempt_count", "INTEGER", true, "0", false},
        {"last_occurrence_id", "VARCHAR", false, nil, false},
        {"last_scheduled_at", "TEXT", false, nil, false},
        {"last_delivered_at", "TEXT", false, nil, false},
        {"last_failure_code", "VARCHAR", false, nil, false},
        {"last_failed_at", "TEXT", false, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false}
      ],
      "jidoka_agents" => [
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
      "jidoka_provider_credentials" => [
        {"encrypted_api_key", "BLOB", true, nil, false},
        {"updated_at", "TEXT", true, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"provider", "VARCHAR", true, nil, true}
      ],
      "jidoka_run_approvals" => [
        {"run_id", "VARCHAR", true, nil, true},
        {"prompt", "TEXT", true, nil, false},
        {"details", "TEXT", true, nil, false},
        {"state", "VARCHAR", true, "'pending'", false},
        {"decision_key", "VARCHAR", false, nil, false},
        {"decision", "VARCHAR", false, nil, false},
        {"decision_data", "TEXT", false, nil, false},
        {"decided_at", "TEXT", false, nil, false},
        {"signalled_at", "TEXT", false, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false}
      ],
      "jidoka_storage_credentials" => [
        {"name", "VARCHAR", true, nil, true},
        {"encrypted_access_key_id", "BLOB", true, nil, false},
        {"encrypted_secret_access_key", "BLOB", true, nil, false},
        {"encrypted_session_token", "BLOB", false, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false}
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
      "jidoka_session_requests" => [
        {"id", "VARCHAR", true, nil, true},
        {"session_id", "VARCHAR", true, nil, false},
        {"agent_id", "VARCHAR", true, nil, false},
        {"idempotency_key", "VARCHAR", true, nil, false},
        {"input", "TEXT", true, nil, false},
        {"stream", "INTEGER", true, "FALSE", false},
        {"input_visibility", "VARCHAR", true, "'visible'", false},
        {"caller_context", "TEXT", true, nil, false},
        {"state", "VARCHAR", true, "'pending'", false},
        {"operation_id", "VARCHAR", false, nil, false},
        {"response", "TEXT", false, nil, false},
        {"failure_code", "VARCHAR", false, nil, false},
        {"failure_details", "TEXT", true, nil, false},
        {"published_at", "TEXT", false, nil, false},
        {"inserted_at", "TEXT", true, nil, false},
        {"updated_at", "TEXT", true, nil, false},
        {"acknowledged_at", "TEXT", false, nil, false},
        {"handoff", "VARCHAR", true, "'session'", false}
      ],
      "jidoka_sessions" => [
        {"id", "VARCHAR", true, nil, true},
        {"agent_id", "VARCHAR", true, nil, false},
        {"agent_stream_version", "INTEGER", true, "1", false},
        {"agent_definition_version", "INTEGER", true, "1", false},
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
