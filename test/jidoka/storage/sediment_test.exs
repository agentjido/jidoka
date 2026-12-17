defmodule Jidoka.Storage.SedimentTest do
  use ExUnit.Case, async: false

  if Application.compile_env!(:jidoka, :storage).target == :desktop do
    test "Desktop test storage uses unencrypted Turso with full-text search enabled" do
      config = Jidoka.Repo.Sqlite.config()

      assert Jidoka.Repo.Sqlite.__adapter__() == Ecto.Adapters.Sediment
      assert config[:encryption] == false
      assert :index_method in config[:experimental]
    end

    test "SQLite preserves the source filter and bound parameters of a left join", context do
      import Ecto.Query
      Jidoka.StorageCase.setup_sandbox(context)
      version = 20_261_031_143_257

      source =
        from row in "schema_migrations",
          where: row.version == ^version,
          select: %{version: row.version}

      query =
        from migration in "schema_migrations",
          left_join: other in ^source,
          on: other.version == migration.version and other.version >= ^version,
          where: migration.version >= ^version,
          order_by: migration.version,
          limit: 2,
          select: {migration.version, other.version}

      assert [{^version, ^version}, {_, nil}] = Jidoka.Repo.Sqlite.all(query)
    end

    test "the enabled Turso engine can create and query a full-text index" do
      root =
        Path.join(
          System.tmp_dir!(),
          "jidoka-sediment-fts-#{System.unique_integer([:positive])}"
        )

      database = Path.join(root, "fts.sqlite3")
      File.mkdir_p!(root)
      on_exit(fn -> File.rm_rf!(root) end)

      assert {:ok, connection} =
               Sediment.Engine.open(database,
                 encryption: false,
                 experimental: [:index_method]
               )

      try do
        assert :ok =
                 Sediment.Engine.execute(
                   connection,
                   "CREATE TABLE documents (id INTEGER PRIMARY KEY, body TEXT NOT NULL)"
                 )

        assert :ok =
                 Sediment.Engine.execute(
                   connection,
                   "INSERT INTO documents (body) VALUES ('embedded Turso search')"
                 )

        assert :ok =
                 Sediment.Engine.execute(
                   connection,
                   "CREATE INDEX documents_fts ON documents USING fts (body)"
                 )

        assert {:ok, statement} =
                 Sediment.Engine.prepare(
                   connection,
                   "SELECT count(*) FROM documents WHERE body MATCH 'Turso'"
                 )

        try do
          assert {:row, [1]} = Sediment.Engine.step(connection, statement)
        after
          assert :ok = Sediment.Engine.release(connection, statement)
        end
      after
        assert :ok = Sediment.Engine.close(connection)
      end
    end
  else
    test "Sediment qualification belongs to the Desktop artifact" do
      assert Jidoka.Storage.target() == :server
    end
  end
end
