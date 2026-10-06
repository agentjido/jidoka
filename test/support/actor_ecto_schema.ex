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
      "jidoka_actors_pkey" => ["id"]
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
      ]
    }
  end
end
