defmodule Jidoka.RealmTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Realm
  alias Jidoka.Realm.Handle
  alias JidokaTest.Agents.RealmAgent

  setup do
    id = "realm-#{Ecto.UUID.generate()}"
    data_root = Application.fetch_env!(:jidoka, :data_root)
    root = Path.expand(Path.join([data_root, "realms", id]))
    on_exit(fn -> File.rm_rf!(root) end)

    %{id: id, root: root}
  end

  test "creates, reads, lists, and updates a persisted definition", %{id: id, root: root} do
    assert {:error, :realm_not_found} = Jidoka.get_realm(id)
    assert {:error, :realm_not_found} = Realm.open(id)

    assert {:ok,
            %{
              id: ^id,
              profile_id: "local-files",
              config: %{"provider" => "local", "access" => "read_write"},
              archived: false
            } = created} = Jidoka.create_realm(id)

    refute File.exists?(root)
    assert {:error, :realm_already_exists} = Jidoka.create_realm(id)
    assert {:ok, ^created} = Jidoka.get_realm(id)
    assert {:ok, [^created]} = Jidoka.list_realms()

    assert {:ok, %{config: %{"access" => "read_only"}} = updated} =
             Jidoka.update_realm(id, %{"access" => "read_only"})

    assert {:ok, ^updated} = Jidoka.get_realm(id)
    assert {:ok, [root: ^root, grants: [:read]]} = Realm.binding(id)
    assert {:ok, handle} = Realm.open(id)
    on_exit(fn -> Realm.close(handle) end)

    assert {:error, %Jido.Realm.Host.Error{code: :policy_denied}} =
             Realm.write(handle, "/input.txt", "denied")
  end

  test "named profiles limit future Realm opens and Agent bindings", %{id: id, root: root} do
    assert {:ok, %{id: "local-files", name: "Local files", provider: "local"} = default} =
             Jidoka.get_realm_profile("local-files")

    assert {:error, :default_realm_profile} =
             Jidoka.update_realm_profile("local-files", "Other", %{})

    assert {:ok, profile} =
             Jidoka.create_realm_profile("review", "Review", "local", %{"access" => "read_only"})

    assert {:ok, [^default, ^profile]} = Jidoka.list_realm_profiles()

    assert {:error, :realm_profile_already_exists} =
             Jidoka.create_realm_profile("review", "Review", "local")

    assert {:ok, %{profile_id: "review"}} = Jidoka.create_realm(id, %{}, profile_id: "review")
    assert {:ok, [root: ^root, grants: [:read]]} = Realm.binding(id)
    assert {:ok, handle} = Realm.open(id)

    assert {:error, %Jido.Realm.Host.Error{code: :policy_denied}} =
             Realm.write(handle, "note.txt", "denied")

    assert {:ok, %{name: "Edit"}} =
             Jidoka.update_realm_profile("review", "Edit", %{"access" => "read_write"})

    assert {:ok, [root: ^root, grants: [:read, :write]]} = Realm.binding(id)
    assert {:ok, %{profile_id: "review"}} = Jidoka.update_realm(id, %{"access" => "read_only"})
    assert {:ok, [root: ^root, grants: [:read]]} = Realm.binding(id)
    assert :ok = Realm.close(handle)
  end

  test "a new owner opens the same files after the previous owner stops", %{id: id, root: root} do
    assert {:ok, _} = Jidoka.create_realm(id)

    owner = start_supervised!({Agent, fn -> nil end})
    assert {:ok, %Handle{id: ^id} = writer} = Realm.open(id, owner: owner)
    assert :ok = Realm.mkdir(writer, "/src")
    assert :ok = Realm.write(writer, "/src/input.txt", "hello")
    assert {:ok, [_]} = Realm.list(writer, "/src")

    assert :ok = stop_supervised(Agent)

    assert {:ok, reader} = Realm.open(id)
    assert {:ok, "hello"} = Realm.read(reader, "/src/input.txt")
    assert :ok = Realm.close(reader)
    assert :ok = Realm.close(reader)
    assert {:ok, [root: ^root, grants: [:read, :write]]} = Realm.binding(id)
  end

  test "archives and restores access without removing files", %{id: id} do
    assert {:ok, _} = Jidoka.create_realm(id)
    assert {:ok, writer} = Realm.open(id)
    assert :ok = Realm.write(writer, "/input.txt", "hello")
    assert :ok = Realm.close(writer)

    assert {:ok, %{archived: true}} = Jidoka.archive_realm(id)
    assert {:ok, [%{id: ^id, archived: true}]} = Jidoka.list_realms()
    assert {:error, :realm_archived} = Realm.open(id)
    assert {:error, :realm_archived} = Realm.binding(id)

    assert {:ok, %{archived: false}} = Jidoka.restore_realm(id)
    assert {:ok, reader} = Realm.open(id)
    assert {:ok, "hello"} = Realm.read(reader, "/input.txt")
    assert :ok = Realm.close(reader)
  end

  test "a second Agent attaches after the first Agent stops", %{id: id} do
    assert {:ok, _} = Jidoka.create_realm(id)
    instance = Jidoka.RealmTest.Instance
    start_supervised!({Jido, name: instance})

    writer = start_agent(instance, "realm-writer", id)

    create = signal("realm.file.create", %{path: "note.txt", content: "hello"})

    assert {:ok, %{status: :committed}} = Jido.AgentServer.call(writer, create)
    assert {:ok, _} = Jido.AgentServer.stop(writer)

    assert {:ok, _} = Jidoka.update_realm(id, %{"access" => "read_only"})
    reader = start_agent(instance, "realm-reader", id)
    read = signal("realm.file.read", %{path: "note.txt"})

    assert {:ok, %{status: :committed, reply: %{data: %{content: "hello"}}}} =
             Jido.AgentServer.call(reader, read)

    edit = signal("realm.file.edit", %{path: "note.txt", content: "denied"})

    assert {:ok, %{status: :failed, error: %{details: %{reason: :permission_denied}}}} =
             Jido.AgentServer.call(reader, edit)
  end

  test "accepts only safe IDs and supported configuration", %{id: id} do
    assert {:error, :invalid_realm_id} = Jidoka.create_realm("../outside")
    assert {:error, :invalid_realm_config} = Jidoka.create_realm(id, %{"root" => "/tmp"})
    assert {:error, :invalid_realm_config} = Jidoka.create_realm(id, %{"provider" => "memory"})
    assert {:error, :invalid_realm_config} = Jidoka.create_realm(id, %{"access" => "execute"})

    assert {:error, :realm_profile_not_found} =
             Jidoka.create_realm(id, %{}, profile_id: "missing")

    assert {:error, :unsupported_realm_provider} =
             Jidoka.create_realm_profile(id, "Docker", "docker")

    assert {:error, :invalid_realm_profile_config} =
             Jidoka.create_realm_profile(id, "Local", "local", %{"root" => "/tmp"})

    assert {:error, :invalid_input} = Realm.open(id, adapter: Jido.VFS.Adapter.Local)
  end

  defp start_agent(instance, agent_id, realm_id) do
    assert {:ok, binding} = Realm.binding(realm_id)

    assert {:ok, pid} =
             Jido.start_agent(instance, RealmAgent,
               id: agent_id,
               plugin_runtime_options: [{Jido.Realm.Plugin, bindings: %{work: binding}}]
             )

    assert :ok = Jido.AgentServer.await_ready(pid)
    pid
  end

  defp signal(type, data) do
    Jido.Signal.new!(type, Map.put(data, :realm, :work), source: "/tests/realm")
  end
end
