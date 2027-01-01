defmodule Pickle.HostTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Jidoka.{Migrator, Release, Storage}
  alias Pickle.Repo

  setup do
    for repo <- Enum.uniq([Repo, Storage.repo()]) do
      owner = Sandbox.start_owner!(repo, shared: true)
      on_exit(fn -> Sandbox.stop_owner(owner) end)
    end

    :ok
  end

  test "the host owns only its migrations and resources" do
    dedicated? = System.get_env("PICKLE_MODE", "shared") != "shared"
    expected = if dedicated?, do: Jidoka.Repo.Postgres, else: Repo
    assert Storage.repo() == expected
    assert is_pid(Process.whereis(Jidoka.Repo.Postgres)) == dedicated?
    assert :ok = Release.check_schema()
    assert Migrator.migrated_version() == 19
    assert {:ok, status} = Storage.migration_status()
    assert length(status) == 19
    assert Enum.all?(status, &match?({:up, _, _}, &1))

    assert {:ok, audit} = Release.audit_report()
    assert audit.migration_versions == Migrator.versions()
    assert [[4]] = Repo.query!("SELECT count(*) FROM schema_migrations").rows

    if System.get_env("PICKLE_MODE") == "schema" do
      assert [["jidoka", 19]] =
               expected.query!("SELECT current_schema(), count(*) FROM jidoka.schema_migrations").rows

      assert [[nil]] = Repo.query!("SELECT to_regclass('public.jidoka_users')").rows
    else
      assert [[19]] = Repo.query!("SELECT count(*) FROM jidoka_schema_migrations").rows
    end

    assert [[2]] =
             expected.query!("""
               SELECT count(*) FROM pg_constraint
               WHERE conname IN ('jidoka_chat_agent_bindings_room_id_fkey','jidoka_chat_messages_room_id_fkey')
               AND confrelid = 'jidoka_chat_rooms'::regclass
             """).rows

    assert {:ok, _} = Ash.create(Pickle.Note, %{})
  end

  test "one sandbox owner covers host records and Jidoka writes with a shared Repo" do
    assert [[0]] = Storage.repo().query!("SELECT count(*) FROM jidoka_users").rows
    assert {:ok, _} = Jidoka.bind_host_owner("pickle", "1", "owner@example.test")
    assert [[1]] = Storage.repo().query!("SELECT count(*) FROM jidoka_users").rows

    for domain <- Application.fetch_env!(:jidoka, :ash_domains),
        resource <- Ash.Domain.Info.resources(domain),
        operation <- [:read, :mutate] do
      assert AshPostgres.DataLayer.Info.repo(resource, operation) == Storage.repo()
    end
  end
end
