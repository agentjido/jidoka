defmodule Jidoka.Release.Schema do
  @moduledoc false

  @desktop_migration 20_261_031_143_257

  @required_columns %{
    "jidoka_auth_tokens" => ~w(jti subject expires_at purpose extra_data created_at updated_at),
    "jido_persistence_records" => ~w(key value write_token),
    "jidoka_agent_events" =>
      ~w(id subject_type subject_id subject_version event_type event_version data metadata inserted_at),
    "jidoka_agent_deletions" =>
      ~w(agent_id state definition_fingerprint last_stream_version last_definition_version runtime_deleted_at deleted_at inserted_at updated_at),
    "jidoka_agent_operations" =>
      ~w(id agent_id idempotency_key signal state result_status result completed_at_ms acknowledged_at inserted_at updated_at),
    "jidoka_background_runs" =>
      ~w(id agent_id idempotency_key workflow_kind input state jido_run_id next_wake_at_ms outcome failure published_at inserted_at updated_at),
    "jidoka_run_approvals" =>
      ~w(run_id prompt details state decision_key decision decision_data decided_at signalled_at inserted_at updated_at),
    "jidoka_agent_provisioning" =>
      ~w(agent_id definition_fingerprint status inserted_at updated_at),
    "jidoka_agents" =>
      ~w(id name description definition initial_state enabled activation stream_version definition_version definition_status inserted_at updated_at),
    "jidoka_agent_schedules" =>
      ~w(id agent_id kind job_key job_data scope_data cron_expression timezone generation signal misfire_policy next_occurrence_at lease_id lease_owner lease_expires_at attempt_count last_occurrence_id last_scheduled_at last_delivered_at inserted_at updated_at),
    "jidoka_chat_agent_bindings" =>
      ~w(id room_id agent_id session_id participant_ref response_policy status inserted_at updated_at),
    "jidoka_chat_messages" => ~w(id room_id sequence payload occurred_at_ms inserted_at),
    "jidoka_chat_rooms" =>
      ~w(id owner_user_id title status members metadata inserted_at updated_at),
    "jidoka_ingress_credentials" =>
      ~w(id agent_id token_hash token_prefix last_used_at revoked_at inserted_at updated_at),
    "jidoka_ingress_items" =>
      ~w(id agent_id signal_id signal_source signal_type signal_subject envelope state attempt_count available_at claim_id claimed_until failure_code failure_details received_at completed_at inserted_at updated_at),
    "jidoka_ingress_lifecycle_entries" =>
      ~w(id item_id transition from_state to_state reason metadata inserted_at),
    "jidoka_ingress_inboxes" =>
      ~w(agent_id status current_item_id lease_expires_at last_received_at last_delivered_at inserted_at updated_at),
    "jidoka_messages" =>
      ~w(id session_id position role payload refs request_id run_id status occurred_at_ms inserted_at),
    "jidoka_session_requests" =>
      ~w(id session_id agent_id idempotency_key input stream input_visibility caller_context state operation_id response failure_code failure_details published_at inserted_at updated_at acknowledged_at handoff),
    "jidoka_provider_credentials" => ~w(provider encrypted_api_key inserted_at updated_at),
    "jidoka_storage_credentials" =>
      ~w(name encrypted_access_key_id encrypted_secret_access_key encrypted_session_token inserted_at updated_at),
    "jidoka_settings" =>
      ~w(id scope_type scope_id key value schema_version updated_by inserted_at updated_at),
    "jidoka_sessions" =>
      ~w(id agent_id agent_stream_version agent_definition_version title status metadata last_message_at_ms closed_at inserted_at updated_at),
    "jidoka_users" => ~w(id node_owner email name hashed_password inserted_at updated_at)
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
      "jidoka_agent_events" => %{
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
      "jidoka_agent_deletions" => %{
        "agent_id" => ["varchar"],
        "state" => ["varchar"],
        "definition_fingerprint" => ["varchar"],
        "last_stream_version" => ["integer"],
        "last_definition_version" => ["integer"],
        "runtime_deleted_at" => ["text"],
        "deleted_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_agent_operations" => %{
        "id" => ["varchar"],
        "agent_id" => ["varchar"],
        "idempotency_key" => ["varchar"],
        "signal" => ["text"],
        "state" => ["varchar"],
        "result_status" => ["varchar"],
        "result" => ["text"],
        "completed_at_ms" => ["integer"],
        "acknowledged_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_background_runs" => %{
        "id" => ["varchar"],
        "agent_id" => ["varchar"],
        "idempotency_key" => ["varchar"],
        "workflow_kind" => ["varchar"],
        "input" => ["text"],
        "state" => ["varchar"],
        "jido_run_id" => ["varchar"],
        "next_wake_at_ms" => ["integer"],
        "outcome" => ["text"],
        "failure" => ["text"],
        "published_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_run_approvals" => %{
        "run_id" => ["varchar"],
        "prompt" => ["text"],
        "details" => ["text"],
        "state" => ["varchar"],
        "decision_key" => ["varchar"],
        "decision" => ["varchar"],
        "decision_data" => ["text"],
        "decided_at" => ["text"],
        "signalled_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_agent_provisioning" => %{
        "agent_id" => ["varchar"],
        "definition_fingerprint" => ["varchar"],
        "status" => ["varchar"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_agents" => %{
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
      "jidoka_agent_schedules" => %{
        "id" => ["varchar"],
        "agent_id" => ["varchar"],
        "kind" => ["varchar"],
        "job_key" => ["varchar"],
        "job_data" => ["blob"],
        "scope_data" => ["blob"],
        "cron_expression" => ["text"],
        "timezone" => ["varchar"],
        "generation" => ["integer"],
        "signal" => ["text"],
        "misfire_policy" => ["varchar"],
        "next_occurrence_at" => ["text"],
        "lease_id" => ["varchar"],
        "lease_owner" => ["varchar"],
        "lease_expires_at" => ["text"],
        "attempt_count" => ["integer"],
        "last_occurrence_id" => ["varchar"],
        "last_scheduled_at" => ["text"],
        "last_delivered_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_chat_agent_bindings" => %{
        "id" => ["varchar"],
        "room_id" => ["varchar"],
        "agent_id" => ["varchar"],
        "session_id" => ["varchar"],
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
      "jidoka_ingress_credentials" => %{
        "id" => ["varchar"],
        "agent_id" => ["varchar"],
        "token_hash" => ["blob"],
        "token_prefix" => ["varchar"],
        "last_used_at" => ["text"],
        "revoked_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_ingress_items" => %{
        "id" => ["varchar"],
        "agent_id" => ["varchar"],
        "signal_id" => ["varchar"],
        "signal_source" => ["text"],
        "signal_type" => ["varchar"],
        "signal_subject" => ["text"],
        "envelope" => ["text"],
        "state" => ["varchar"],
        "attempt_count" => ["integer"],
        "available_at" => ["text"],
        "claim_id" => ["varchar"],
        "claimed_until" => ["text"],
        "failure_code" => ["varchar"],
        "failure_details" => ["text"],
        "received_at" => ["text"],
        "completed_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"]
      },
      "jidoka_ingress_lifecycle_entries" => %{
        "id" => ["varchar"],
        "item_id" => ["varchar"],
        "transition" => ["varchar"],
        "from_state" => ["varchar"],
        "to_state" => ["varchar"],
        "reason" => ["text"],
        "metadata" => ["text"],
        "inserted_at" => ["text"]
      },
      "jidoka_ingress_inboxes" => %{
        "agent_id" => ["varchar"],
        "status" => ["varchar"],
        "current_item_id" => ["varchar"],
        "lease_expires_at" => ["text"],
        "last_received_at" => ["text"],
        "last_delivered_at" => ["text"],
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
      "jidoka_session_requests" => %{
        "id" => ["varchar"],
        "session_id" => ["varchar"],
        "agent_id" => ["varchar"],
        "idempotency_key" => ["varchar"],
        "input" => ["text"],
        "stream" => ["integer"],
        "input_visibility" => ["varchar"],
        "caller_context" => ["text"],
        "state" => ["varchar"],
        "operation_id" => ["varchar"],
        "response" => ["text"],
        "failure_code" => ["varchar"],
        "failure_details" => ["text"],
        "published_at" => ["text"],
        "inserted_at" => ["text"],
        "updated_at" => ["text"],
        "acknowledged_at" => ["text"],
        "handoff" => ["varchar"]
      },
      "jidoka_sessions" => %{
        "id" => ["varchar"],
        "agent_id" => ["varchar"],
        "agent_stream_version" => ["integer"],
        "agent_definition_version" => ["integer"],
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
        "node_owner" => ["integer"],
        "email" => ["citext"],
        "name" => ["varchar"],
        "hashed_password" => ["text"],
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
      "jidoka_agent_events" => %{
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
      "jidoka_agent_deletions" => %{
        "agent_id" => ["character varying"],
        "state" => ["character varying"],
        "definition_fingerprint" => ["character varying"],
        "last_stream_version" => ["integer"],
        "last_definition_version" => ["integer"],
        "runtime_deleted_at" => ["timestamp without time zone"],
        "deleted_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_agent_operations" => %{
        "id" => ["character varying"],
        "agent_id" => ["character varying"],
        "idempotency_key" => ["character varying"],
        "signal" => ["jsonb"],
        "state" => ["character varying"],
        "result_status" => ["character varying"],
        "result" => ["jsonb"],
        "completed_at_ms" => ["bigint"],
        "acknowledged_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_background_runs" => %{
        "id" => ["character varying"],
        "agent_id" => ["character varying"],
        "idempotency_key" => ["character varying"],
        "workflow_kind" => ["character varying"],
        "input" => ["jsonb"],
        "state" => ["character varying"],
        "jido_run_id" => ["character varying"],
        "next_wake_at_ms" => ["bigint"],
        "outcome" => ["jsonb"],
        "failure" => ["jsonb"],
        "published_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_run_approvals" => %{
        "run_id" => ["character varying"],
        "prompt" => ["text"],
        "details" => ["jsonb"],
        "state" => ["character varying"],
        "decision_key" => ["character varying"],
        "decision" => ["character varying"],
        "decision_data" => ["jsonb"],
        "decided_at" => ["timestamp without time zone"],
        "signalled_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_agent_provisioning" => %{
        "agent_id" => ["character varying"],
        "definition_fingerprint" => ["character varying"],
        "status" => ["character varying"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_agents" => %{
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
      "jidoka_agent_schedules" => %{
        "id" => ["character varying"],
        "agent_id" => ["character varying"],
        "kind" => ["character varying"],
        "job_key" => ["character varying"],
        "job_data" => ["bytea"],
        "scope_data" => ["bytea"],
        "cron_expression" => ["text"],
        "timezone" => ["character varying"],
        "generation" => ["integer"],
        "signal" => ["jsonb"],
        "misfire_policy" => ["character varying"],
        "next_occurrence_at" => ["timestamp without time zone"],
        "lease_id" => ["character varying"],
        "lease_owner" => ["character varying"],
        "lease_expires_at" => ["timestamp without time zone"],
        "attempt_count" => ["integer"],
        "last_occurrence_id" => ["character varying"],
        "last_scheduled_at" => ["timestamp without time zone"],
        "last_delivered_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_chat_agent_bindings" => %{
        "id" => ["character varying"],
        "room_id" => ["character varying"],
        "agent_id" => ["character varying"],
        "session_id" => ["character varying"],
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
      "jidoka_ingress_credentials" => %{
        "id" => ["character varying"],
        "agent_id" => ["character varying"],
        "token_hash" => ["bytea"],
        "token_prefix" => ["character varying"],
        "last_used_at" => ["timestamp without time zone"],
        "revoked_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_ingress_items" => %{
        "id" => ["character varying"],
        "agent_id" => ["character varying"],
        "signal_id" => ["character varying"],
        "signal_source" => ["text"],
        "signal_type" => ["character varying"],
        "signal_subject" => ["text"],
        "envelope" => ["jsonb"],
        "state" => ["character varying"],
        "attempt_count" => ["integer"],
        "available_at" => ["timestamp without time zone"],
        "claim_id" => ["character varying"],
        "claimed_until" => ["timestamp without time zone"],
        "failure_code" => ["character varying"],
        "failure_details" => ["jsonb"],
        "received_at" => ["timestamp without time zone"],
        "completed_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"]
      },
      "jidoka_ingress_lifecycle_entries" => %{
        "id" => ["character varying"],
        "item_id" => ["character varying"],
        "transition" => ["character varying"],
        "from_state" => ["character varying"],
        "to_state" => ["character varying"],
        "reason" => ["text"],
        "metadata" => ["jsonb"],
        "inserted_at" => ["timestamp without time zone"]
      },
      "jidoka_ingress_inboxes" => %{
        "agent_id" => ["character varying"],
        "status" => ["character varying"],
        "current_item_id" => ["character varying"],
        "lease_expires_at" => ["timestamp without time zone"],
        "last_received_at" => ["timestamp without time zone"],
        "last_delivered_at" => ["timestamp without time zone"],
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
      "jidoka_session_requests" => %{
        "id" => ["character varying"],
        "session_id" => ["character varying"],
        "agent_id" => ["character varying"],
        "idempotency_key" => ["character varying"],
        "input" => ["text"],
        "stream" => ["boolean"],
        "input_visibility" => ["character varying"],
        "caller_context" => ["jsonb"],
        "state" => ["character varying"],
        "operation_id" => ["character varying"],
        "response" => ["jsonb"],
        "failure_code" => ["character varying"],
        "failure_details" => ["jsonb"],
        "published_at" => ["timestamp without time zone"],
        "inserted_at" => ["timestamp without time zone"],
        "updated_at" => ["timestamp without time zone"],
        "acknowledged_at" => ["timestamp without time zone"],
        "handoff" => ["character varying"]
      },
      "jidoka_sessions" => %{
        "id" => ["character varying"],
        "agent_id" => ["character varying"],
        "agent_stream_version" => ["integer"],
        "agent_definition_version" => ["integer"],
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
    "jidoka_agent_deletions" => %{
      "state" => ["blocking"]
    },
    "jidoka_agent_events" => %{
      "event_version" => ["1"],
      "metadata" => ["{}"]
    },
    "jidoka_agent_operations" => %{
      "state" => ["pending"]
    },
    "jidoka_background_runs" => %{
      "state" => ["pending"]
    },
    "jidoka_run_approvals" => %{
      "state" => ["pending"]
    },
    "jidoka_agent_provisioning" => %{
      "status" => ["pending"]
    },
    "jidoka_agents" => %{
      "description" => ["''"],
      "initial_state" => ["{}"],
      "enabled" => ["false", "0"],
      "activation" => ["lazy"],
      "stream_version" => ["1"],
      "definition_version" => ["1"],
      "definition_status" => ["ready"]
    },
    "jidoka_agent_schedules" => %{
      "misfire_policy" => ["fire_once"],
      "attempt_count" => ["0"]
    },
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
    "jidoka_ingress_items" => %{
      "state" => ["available"],
      "attempt_count" => ["0"],
      "failure_details" => ["{}"]
    },
    "jidoka_ingress_lifecycle_entries" => %{
      "metadata" => ["{}"]
    },
    "jidoka_ingress_inboxes" => %{
      "status" => ["active"]
    },
    "jidoka_messages" => %{
      "refs" => ["{}"]
    },
    "jidoka_settings" => %{
      "schema_version" => ["1"]
    },
    "jidoka_session_requests" => %{
      "stream" => ["false", "0"],
      "input_visibility" => ["visible"],
      "state" => ["pending"],
      "handoff" => ["session"]
    },
    "jidoka_sessions" => %{
      "title" => ["New conversation"],
      "status" => ["open"],
      "metadata" => ["{}"],
      "last_message_at_ms" => ["0"]
    },
    "jidoka_users" => %{
      "node_owner" => ["false", "0"]
    }
  }

  @nullable_columns MapSet.new([
                      {"jidoka_agent_deletions", "runtime_deleted_at"},
                      {"jidoka_agent_deletions", "deleted_at"},
                      {"jidoka_agent_operations", "result_status"},
                      {"jidoka_agent_operations", "result"},
                      {"jidoka_agent_operations", "completed_at_ms"},
                      {"jidoka_agent_operations", "acknowledged_at"},
                      {"jidoka_background_runs", "next_wake_at_ms"},
                      {"jidoka_background_runs", "outcome"},
                      {"jidoka_background_runs", "failure"},
                      {"jidoka_background_runs", "published_at"},
                      {"jidoka_run_approvals", "decision_key"},
                      {"jidoka_run_approvals", "decision"},
                      {"jidoka_run_approvals", "decision_data"},
                      {"jidoka_run_approvals", "decided_at"},
                      {"jidoka_run_approvals", "signalled_at"},
                      {"jidoka_agent_schedules", "cron_expression"},
                      {"jidoka_agent_schedules", "generation"},
                      {"jidoka_agent_schedules", "next_occurrence_at"},
                      {"jidoka_agent_schedules", "lease_id"},
                      {"jidoka_agent_schedules", "lease_owner"},
                      {"jidoka_agent_schedules", "lease_expires_at"},
                      {"jidoka_agent_schedules", "last_occurrence_id"},
                      {"jidoka_agent_schedules", "last_scheduled_at"},
                      {"jidoka_agent_schedules", "last_delivered_at"},
                      {"jidoka_chat_agent_bindings", "session_id"},
                      {"jidoka_ingress_credentials", "last_used_at"},
                      {"jidoka_ingress_credentials", "revoked_at"},
                      {"jidoka_ingress_items", "signal_subject"},
                      {"jidoka_ingress_items", "claim_id"},
                      {"jidoka_ingress_items", "claimed_until"},
                      {"jidoka_ingress_items", "failure_code"},
                      {"jidoka_ingress_items", "completed_at"},
                      {"jidoka_ingress_lifecycle_entries", "from_state"},
                      {"jidoka_ingress_lifecycle_entries", "reason"},
                      {"jidoka_ingress_inboxes", "current_item_id"},
                      {"jidoka_ingress_inboxes", "lease_expires_at"},
                      {"jidoka_ingress_inboxes", "last_received_at"},
                      {"jidoka_ingress_inboxes", "last_delivered_at"},
                      {"jidoka_session_requests", "operation_id"},
                      {"jidoka_session_requests", "response"},
                      {"jidoka_session_requests", "failure_code"},
                      {"jidoka_session_requests", "published_at"},
                      {"jidoka_session_requests", "acknowledged_at"},
                      {"jidoka_sessions", "closed_at"},
                      {"jidoka_settings", "updated_by"},
                      {"jidoka_storage_credentials", "encrypted_session_token"},
                      {"jidoka_users", "name"}
                    ])

  @required_primary_keys %{
    "jidoka_auth_tokens" => ["jti"],
    "jido_persistence_records" => ["key"],
    "jidoka_agent_events" => ["id"],
    "jidoka_agent_deletions" => ["agent_id"],
    "jidoka_agent_operations" => ["id"],
    "jidoka_background_runs" => ["id"],
    "jidoka_run_approvals" => ["run_id"],
    "jidoka_agent_provisioning" => ["agent_id"],
    "jidoka_agents" => ["id"],
    "jidoka_agent_schedules" => ["id"],
    "jidoka_chat_agent_bindings" => ["id"],
    "jidoka_chat_messages" => ["id"],
    "jidoka_chat_rooms" => ["id"],
    "jidoka_ingress_credentials" => ["id"],
    "jidoka_ingress_items" => ["id"],
    "jidoka_ingress_lifecycle_entries" => ["id"],
    "jidoka_ingress_inboxes" => ["agent_id"],
    "jidoka_messages" => ["id"],
    "jidoka_provider_credentials" => ["provider"],
    "jidoka_storage_credentials" => ["name"],
    "jidoka_settings" => ["id"],
    "jidoka_session_requests" => ["id"],
    "jidoka_sessions" => ["id"],
    "jidoka_users" => ["id"]
  }

  @required_indexes %{
    "jidoka_agent_operations_agent_idempotency_index" => %{
      table: "jidoka_agent_operations",
      tokens: ["unique", "agent_id", "idempotency_key"]
    },
    "jidoka_agent_operations_agent_state_index" => %{
      table: "jidoka_agent_operations",
      tokens: ["agent_id", "state"]
    },
    "jidoka_background_runs_agent_idempotency_index" => %{
      table: "jidoka_background_runs",
      tokens: ["unique", "agent_id", "idempotency_key"]
    },
    "jidoka_background_runs_jido_run_id_index" => %{
      table: "jidoka_background_runs",
      tokens: ["unique", "jido_run_id"]
    },
    "jidoka_background_runs_recovery_index" => %{
      table: "jidoka_background_runs",
      tokens: ["state", "inserted_at"]
    },
    "jidoka_run_approvals_decision_key_index" => %{
      table: "jidoka_run_approvals",
      tokens: ["unique", "decision_key", "where"]
    },
    "jidoka_run_approvals_state_index" => %{
      table: "jidoka_run_approvals",
      tokens: ["state", "inserted_at"]
    },
    "jidoka_agent_schedules_agent_job_index" => %{
      table: "jidoka_agent_schedules",
      tokens: ["unique", "agent_id", "job_key"]
    },
    "jidoka_agent_schedules_due_index" => %{
      table: "jidoka_agent_schedules",
      tokens: ["next_occurrence_at", "lease_expires_at"]
    },
    "jidoka_agent_schedules_lease_index" => %{
      table: "jidoka_agent_schedules",
      tokens: ["unique", "lease_id", "is not null"]
    },
    "jidoka_agent_events_event_type_index" => %{
      table: "jidoka_agent_events",
      tokens: ["event_type"]
    },
    "jidoka_agent_events_subject_version_index" => %{
      table: "jidoka_agent_events",
      tokens: ["unique", "subject_type", "subject_id", "subject_version"]
    },
    "jidoka_chat_agent_bindings_room_agent_index" => %{
      table: "jidoka_chat_agent_bindings",
      tokens: ["unique", "room_id", "agent_id"]
    },
    "jidoka_chat_agent_bindings_session_index" => %{
      table: "jidoka_chat_agent_bindings",
      tokens: ["session_id"]
    },
    "jidoka_chat_messages_room_activity_index" => %{
      table: "jidoka_chat_messages",
      tokens: ["room_id", "inserted_at"]
    },
    "jidoka_chat_messages_room_sequence_index" => %{
      table: "jidoka_chat_messages",
      tokens: ["unique", "room_id", "sequence"]
    },
    "jidoka_chat_rooms_owner_activity_index" => %{
      table: "jidoka_chat_rooms",
      tokens: ["owner_user_id", "updated_at"]
    },
    "jidoka_agents_enabled_activation_index" => %{
      table: "jidoka_agents",
      tokens: ["enabled", "activation"]
    },
    "jidoka_ingress_credentials_agent_active_index" => %{
      table: "jidoka_ingress_credentials",
      tokens: ["agent_id", "revoked_at"]
    },
    "jidoka_ingress_credentials_token_hash_index" => %{
      table: "jidoka_ingress_credentials",
      tokens: ["unique", "token_hash"]
    },
    "jidoka_ingress_items_claim_index" => %{
      table: "jidoka_ingress_items",
      tokens: ["unique", "claim_id", "is not null"]
    },
    "jidoka_ingress_items_runnable_index" => %{
      table: "jidoka_ingress_items",
      tokens: ["state", "available_at", "agent_id"]
    },
    "jidoka_ingress_items_signal_identity_index" => %{
      table: "jidoka_ingress_items",
      tokens: ["unique", "agent_id", "signal_source", "signal_id"]
    },
    "jidoka_ingress_lifecycle_item_history_index" => %{
      table: "jidoka_ingress_lifecycle_entries",
      tokens: ["item_id", "inserted_at"]
    },
    "jidoka_messages_session_position_index" => %{
      table: "jidoka_messages",
      tokens: ["unique", "session_id", "position"]
    },
    "jidoka_messages_session_request_index" => %{
      table: "jidoka_messages",
      tokens: ["session_id", "request_id"]
    },
    "jidoka_session_requests_idempotency_index" => %{
      table: "jidoka_session_requests",
      tokens: ["unique", "session_id", "idempotency_key"]
    },
    "jidoka_session_requests_operation_index" => %{
      table: "jidoka_session_requests",
      tokens: ["unique", "operation_id", "where"]
    },
    "jidoka_session_requests_recovery_index" => %{
      table: "jidoka_session_requests",
      tokens: ["state", "inserted_at"]
    },
    "jidoka_settings_unique_scope_key_index" => %{
      table: "jidoka_settings",
      tokens: ["unique", "scope_type", "scope_id", "key"]
    },
    "jidoka_sessions_agent_activity_index" => %{
      table: "jidoka_sessions",
      tokens: ["agent_id", "updated_at"]
    },
    "jidoka_sessions_agent_definition_index" => %{
      table: "jidoka_sessions",
      tokens: ["agent_id", "agent_definition_version"]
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
    "jidoka_agent_operations_result_status" => %{
      table: "jidoka_agent_operations",
      tokens: ["result_status", "committed", "failed", "cancelled", "timed_out"]
    },
    "jidoka_agent_operations_state" => %{
      table: "jidoka_agent_operations",
      tokens: ["state", "pending", "submitted", "terminal", "acknowledged"]
    },
    "jidoka_background_runs_state" => %{
      table: "jidoka_background_runs",
      tokens: ["state", "pending", "running", "waiting", "completed", "failed", "uncertain"]
    },
    "jidoka_background_runs_workflow_kind" => %{
      table: "jidoka_background_runs",
      tokens: ["workflow_kind", "agent_readiness", "agent_approval", "timer_delivery"]
    },
    "jidoka_run_approvals_state" => %{
      table: "jidoka_run_approvals",
      tokens: ["state", "pending", "decided"]
    },
    "jidoka_run_approvals_decision" => %{
      table: "jidoka_run_approvals",
      tokens: ["decision", "approved", "denied"]
    },
    "jidoka_run_approvals_decision_state" => %{
      table: "jidoka_run_approvals",
      tokens: ["state", "pending", "decided", "decision_key", "decision_data", "decided_at"]
    },
    "jidoka_agent_provisioning_status" => %{
      table: "jidoka_agent_provisioning",
      tokens: ["status", "pending", "ready"]
    },
    "jidoka_agent_schedules_attempt_count_nonnegative" => %{
      table: "jidoka_agent_schedules",
      tokens: ["attempt_count", ">= 0"]
    },
    "jidoka_agent_schedules_kind" => %{
      table: "jidoka_agent_schedules",
      tokens: ["kind", "cron", "once"]
    },
    "jidoka_agent_schedules_misfire_policy" => %{
      table: "jidoka_agent_schedules",
      tokens: ["misfire_policy", "fire_once", "skip"]
    },
    "jidoka_agents_activation" => %{
      table: "jidoka_agents",
      tokens: ["activation", "eager", "lazy"]
    },
    "jidoka_agents_definition_status" => %{
      table: "jidoka_agents",
      tokens: ["definition_status", "ready", "reset_pending"]
    },
    "jidoka_agents_definition_version_positive" => %{
      table: "jidoka_agents",
      tokens: ["definition_version", "> 0"]
    },
    "jidoka_agents_pending_disabled" => %{
      table: "jidoka_agents",
      tokens: ["definition_status", "reset_pending", "enabled", "false"]
    },
    "jidoka_agents_stream_version_positive" => %{
      table: "jidoka_agents",
      tokens: ["stream_version", "> 0"]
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
    "jidoka_ingress_items_attempt_count_nonnegative" => %{
      table: "jidoka_ingress_items",
      tokens: ["attempt_count", ">= 0"]
    },
    "jidoka_ingress_items_state" => %{
      table: "jidoka_ingress_items",
      tokens: ["state", "available", "claimed", "completed", "dead_letter", "discarded"]
    },
    "jidoka_ingress_inboxes_status" => %{
      table: "jidoka_ingress_inboxes",
      tokens: ["status", "active", "paused"]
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
    "jidoka_sessions_agent_definition_version_positive" => %{
      table: "jidoka_sessions",
      tokens: ["agent_definition_version", "> 0"]
    },
    "jidoka_sessions_agent_stream_version_positive" => %{
      table: "jidoka_sessions",
      tokens: ["agent_stream_version", "> 0"]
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
  @migration_source_tables ~w(jido_persistence_records jidoka_agent_events jidoka_agents)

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
