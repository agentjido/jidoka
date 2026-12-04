defmodule Jidoka.Realm.ContractsTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jidoka.Realm
  alias Jidoka.Realm.{Domain, Handle, Profile, Record}

  @moduletag :unit

  @id "review-notes"
  @profile %Profile{
    id: "local-files",
    name: "Local files",
    provider: "local",
    config: %{"access" => "read_write"}
  }
  @realm %Record{
    id: @id,
    profile_id: "local-files",
    archived: false,
    config: %{"provider" => "local", "access" => "read_write"}
  }

  test "validates identifiers, configuration, and open options before changing storage" do
    reject(Ash, :create, 3)

    stub(Ash, :get, fn
      Profile, "local-files", _opts -> {:ok, @profile}
      Profile, "missing", _opts -> missing()
    end)

    for id <- [nil, "../outside", "", "Upper"] do
      assert Jidoka.create_realm(id) == {:error, :invalid_realm_id}
      assert Jidoka.get_realm_profile(id) == {:error, :invalid_realm_profile_id}
    end

    for config <- [nil, %{"root" => "/tmp"}, %{"provider" => "memory"}, %{"access" => "execute"}] do
      assert Jidoka.create_realm(@id, config) == {:error, :invalid_realm_config}
    end

    assert Jidoka.create_realm(@id, %{}, profile_id: "missing") ==
             {:error, :realm_profile_not_found}

    assert Jidoka.create_realm(@id, %{}, owner: self()) == {:error, :invalid_input}
    assert Realm.open(@id, owner: nil) == {:error, :invalid_input}

    assert Jidoka.create_realm_profile(@id, "Docker", "docker") ==
             {:error, :unsupported_realm_provider}

    assert Jidoka.create_realm_profile(@id, "Local", "local", %{"root" => "/tmp"}) ==
             {:error, :invalid_realm_profile_config}

    for name <- [nil, "", <<"bad", 0>>, String.duplicate("á", 101)] do
      assert Jidoka.create_realm_profile(@id, name, "local") ==
               {:error, :invalid_realm_profile_name}
    end

    assert Jidoka.update_realm_profile("local-files", "Other", %{}) ==
             {:error, :default_realm_profile}
  end

  test "exposes public definitions and distinguishes duplicate and unavailable storage" do
    stub(Ash, :get, fn Profile, "local-files", _opts -> {:ok, @profile} end)
    expected_config = @realm.config

    expect(Ash, :create, fn Record,
                            %{id: @id, profile_id: "local-files", config: ^expected_config},
                            opts ->
      assert opts == [action: :define, domain: Domain, authorize?: false]
      {:ok, @realm}
    end)

    assert {:ok, public} = Jidoka.create_realm(@id)

    assert public ==
             Map.take(@realm, [:id, :profile_id, :config, :archived, :inserted_at, :updated_at])

    stub(Ash, :create, fn Record, _attrs, _opts -> {:error, :unavailable} end)

    expect(Ash, :get, fn
      Profile, "local-files", _opts -> {:ok, @profile}
    end)

    expect(Ash, :get, fn Record, @id, _opts -> {:ok, @realm} end)
    assert Jidoka.create_realm(@id) == {:error, :realm_already_exists}

    expect(Ash, :get, fn Profile, "local-files", _opts -> {:ok, @profile} end)
    expect(Ash, :get, fn Record, @id, _opts -> {:error, :read_failed} end)
    assert Jidoka.create_realm(@id) == {:error, :realm_storage_error}

    expect(Ash, :read, fn query, _opts ->
      assert query.resource == Record
      assert query.sort == [id: :asc]
      {:ok, [@realm]}
    end)

    expect(Ash, :read, fn query, _opts ->
      assert query.resource == Profile
      {:error, :read_failed}
    end)

    assert Jidoka.list_realms() == {:ok, [public]}
    assert Jidoka.list_realm_profiles() == {:error, :realm_storage_error}
  end

  test "normalizes profile updates and maps rejected Realm writes" do
    profile = %{@profile | id: "review"}

    stub(Ash, :get, fn
      Profile, "review", _opts -> {:ok, profile}
      Profile, "local-files", _opts -> {:ok, @profile}
      Record, @id, _opts -> {:ok, @realm}
    end)

    expect(Ash, :create, fn Profile, attrs, opts ->
      assert attrs == %{
               id: "review",
               name: "Review",
               provider: "local",
               config: %{"access" => "read_write"}
             }

      assert opts[:action] == :define
      {:ok, struct!(Profile, attrs)}
    end)

    assert {:ok, %{name: "Review"}} = Jidoka.create_realm_profile("review", " Review ", "local")

    expect(Ash, :update, fn ^profile, attrs, opts ->
      assert attrs == %{name: "Read", config: %{"access" => "read_only"}}
      assert opts[:action] == :configure
      {:ok, struct!(profile, attrs)}
    end)

    expect(Ash, :update, fn @realm,
                            %{config: %{"access" => "read_only", "provider" => "local"}},
                            opts ->
      assert opts[:action] == :configure
      {:error, :write_failed}
    end)

    assert {:ok, %{config: %{"access" => "read_only"}}} =
             Jidoka.update_realm_profile("review", " Read ", %{"access" => "read_only"})

    assert Jidoka.update_realm(@id, %{"access" => "read_only"}) == {:error, :realm_storage_error}

    expect(Ash, :update, fn @realm, %{archived: true}, opts ->
      assert opts[:action] == :set_archived
      {:ok, %{@realm | archived: true}}
    end)

    assert {:ok, %{archived: true}} = Jidoka.archive_realm(@id)

    expect(Ash, :update, fn @realm, %{archived: false}, opts ->
      assert opts[:action] == :set_archived
      {:ok, @realm}
    end)

    assert {:ok, %{archived: false}} = Jidoka.restore_realm(@id)
    assert {:ok, %{id: @id}} = Jidoka.get_realm(@id)
  end

  @tag :tmp_dir
  test "inspects a tree without creating it and opens it with the saved policy", %{tmp_dir: root} do
    previous = Application.fetch_env(:jidoka, :data_root)
    Application.put_env(:jidoka, :data_root, root)

    on_exit(fn -> restore_root(previous) end)

    stub(Ash, :get, fn
      Profile, "local-files", _opts -> {:ok, @profile}
      Record, @id, _opts -> {:ok, @realm}
    end)

    tree = Path.join([root, "realms", @id])
    assert Realm.inspection(@realm, @profile) == {:ok, %{access: :read_write, tree: :not_created}}
    refute File.exists?(tree)
    owner = self()
    host = %Jido.Realm.Host.Handle{id: @id, lifetime: owner}

    expect(Jido.Realm.Host, :open, fn
      [
        id: @id,
        profile: %{checkout: ^tree, provider: :local, policy: [:read, :write]},
        owner: ^owner
      ] ->
        assert File.dir?(tree)
        {:ok, host}
    end)

    assert {:ok, %Handle{id: @id, resource: ^host}} = Realm.open(@id, owner: owner)
    assert {:ok, [root: ^tree, grants: [:read, :write]]} = Realm.binding(@id)
    assert Realm.inspection(@realm, @profile) == {:ok, %{access: :read_write, tree: :present}}

    archived = %{@realm | archived: true}
    assert Realm.inspection(archived, @profile) == {:ok, %{access: :blocked, tree: :present}}
    expect(Ash, :get, fn Record, @id, _opts -> {:ok, archived} end)
    assert Realm.binding(@id) == {:error, :realm_archived}

    assert Realm.inspection(@realm, %{@profile | id: "other"}) ==
             {:error, :realm_profile_unavailable}
  end

  @tag :tmp_dir
  test "default binding reuses a Realm created by a concurrent caller", %{tmp_dir: root} do
    previous = Application.fetch_env(:jidoka, :data_root)
    Application.put_env(:jidoka, :data_root, root)
    on_exit(fn -> restore_root(previous) end)

    realm = %{@realm | id: "default"}
    expect(Ash, :get, fn Record, "default", _opts -> missing() end)
    expect(Ash, :get, fn Profile, "local-files", _opts -> {:ok, @profile} end)
    expect(Ash, :get, fn Record, "default", _opts -> {:ok, realm} end)
    expect(Ash, :get, fn Record, "default", _opts -> {:ok, realm} end)
    expect(Ash, :get, fn Profile, "local-files", _opts -> {:ok, @profile} end)

    expect(Ash, :create, fn Record, %{id: "default"}, _opts ->
      {:error, :duplicate}
    end)

    assert {:ok, [root: path, grants: [:read, :write]]} = Realm.default_binding()
    assert path == Path.join([root, "realms", "default"])
    assert File.dir?(path)
  end

  test "normalizes root and workspace paths at the host boundary" do
    resource = %Jido.Realm.Host.Handle{id: @id, lifetime: self()}
    host = Jido.Realm.Host
    handle = %Handle{id: @id, resource: resource}

    expect(host, :list, fn ^resource, "." -> {:ok, ["docs"]} end)
    expect(host, :mkdir, fn ^resource, "docs" -> :ok end)
    expect(host, :write, fn ^resource, "docs/page.txt", "draft" -> :ok end)
    expect(host, :read, fn ^resource, "docs/page.txt" -> {:ok, "draft"} end)
    expect(host, :delete, fn ^resource, "docs/page.txt" -> :ok end)
    expect(host, :close, fn ^resource -> :ok end)

    assert Realm.list(handle, "/") == {:ok, ["docs"]}
    assert :ok = Realm.mkdir(handle, "/docs")
    assert :ok = Realm.write(handle, "docs/page.txt", "draft")
    assert Realm.read(handle, "/docs/page.txt") == {:ok, "draft"}
    assert :ok = Realm.delete(handle, "/docs/page.txt")
    assert :ok = Realm.close(handle)
  end

  defp restore_root({:ok, value}), do: Application.put_env(:jidoka, :data_root, value)
  defp restore_root(:error), do: Application.delete_env(:jidoka, :data_root)

  defp missing do
    {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{}]}}
  end
end
