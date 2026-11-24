defmodule Jidoka.Release.SchemaCheckTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Release.Migrator
  alias Jidoka.Release.Schema

  test "the selected migrated schema passes the startup check" do
    assert :ok = Migrator.schema_check()

    assert {:ok, catalog} =
             Schema.catalog(Repo, &Ecto.Adapters.SQL.query/3, Jidoka.Storage.target())

    assert "jidoka_agent_revision" in catalog.tables
    assert :ok = Schema.validate(catalog, Jidoka.Storage.target(), :current)

    missing_index =
      update_in(catalog.indexes, fn indexes ->
        Enum.reject(indexes, &(&1.name == "jidoka_settings_unique_scope_key_index"))
      end)

    assert {:error, :required_indexes} =
             Schema.validate(missing_index, Jidoka.Storage.target(), :current)

    wrong_column_type =
      put_in(
        catalog,
        [:column_details, "jidoka_agent_revision", "version", :type],
        "text"
      )

    assert {:error, :column_contracts} =
             Schema.validate(wrong_column_type, Jidoka.Storage.target(), :current)

    nullable_column =
      put_in(
        catalog,
        [:column_details, "jidoka_agent_revision", "document", :nullable],
        true
      )

    assert {:error, :column_contracts} =
             Schema.validate(nullable_column, Jidoka.Storage.target(), :current)

    wrong_default =
      put_in(
        catalog,
        [:column_details, "jidoka_settings", "schema_version", :default],
        "'pending'"
      )

    assert {:error, :column_contracts} =
             Schema.validate(wrong_default, Jidoka.Storage.target(), :current)

    wrong_primary_key =
      put_in(catalog, [:primary_keys, "jidoka_agent_revision"], ["agent_id"])

    assert {:error, :primary_keys} =
             Schema.validate(wrong_primary_key, Jidoka.Storage.target(), :current)

    wrong_index =
      update_in(catalog.indexes, fn indexes ->
        Enum.map(indexes, fn
          %{name: "jidoka_settings_unique_scope_key_index"} = index ->
            %{index | definition: "CREATE UNIQUE INDEX ON jidoka_settings (schema_version)"}

          index ->
            index
        end)
      end)

    assert {:error, :required_indexes} =
             Schema.validate(wrong_index, Jidoka.Storage.target(), :current)

    wrong_constraint =
      update_in(catalog.constraints, fn constraints ->
        Enum.map(constraints, fn
          %{name: "jidoka_settings_schema_version_positive"} = constraint ->
            %{constraint | definition: "CHECK (schema_version >= 0)"}

          constraint ->
            constraint
        end)
      end)

    assert {:error, :required_constraints} =
             Schema.validate(wrong_constraint, Jidoka.Storage.target(), :current)
  end

  test "pending migrations and missing tables stop startup" do
    assert {:error, {:schema_check_failed, {:pending_migrations, [2]}}} =
             Migrator.check_schema(
               migrations: fn -> [{:up, 1, "first"}, {:down, 2, "second"}] end
             )

    assert {:error, {:schema_check_failed, :required_tables}} =
             Migrator.check_schema(
               migrations: fn -> [{:up, 1, "first"}] end,
               query: fn _repo, _statement, _params -> {:error, :missing} end
             )
  end

  test "a completed old Agent schema requires a database reset" do
    query = fn _repo, statement, [] ->
      cond do
        String.contains?(statement, "jidoka_agent_revision") ->
          {:error, :missing_new_columns}

        String.contains?(statement, "FROM jidoka_agents") ->
          {:ok, %{rows: []}}

        true ->
          {:ok, %{rows: []}}
      end
    end

    assert {:error, {:schema_check_failed, :reset_required}} =
             Migrator.check_schema(
               migrations: fn -> [{:up, 1, "completed_base"}] end,
               query: query
             )
  end
end
