defmodule Jidoka.SettingsUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.Settings
  alias Jidoka.Settings.{Domain, Setting}

  test "normalizes a user setting and its audit fields before writing" do
    expect(Ash, :create, fn %Ash.Changeset{resource: Setting} = changeset, opts ->
      assert changeset.attributes.scope_type == :user
      assert changeset.attributes.scope_id == "owner"
      assert changeset.attributes.key == "appearance.theme"
      assert changeset.attributes.value == %{"value" => %{"mode" => "dark"}}
      assert changeset.attributes.schema_version == 2
      assert changeset.attributes.updated_by == "maintainer"
      assert opts == [domain: Domain, authorize?: false]
      {:ok, %Setting{}}
    end)

    assert :ok =
             Settings.put_for_user(" owner ", "appearance.theme", %{mode: "dark"},
               schema_version: 2,
               updated_by: " maintainer "
             )
  end

  test "rejects non-string keys, invalid scopes, and non-JSON values" do
    assert {:error, :invalid_key} = Settings.put(:theme, "dark")
    assert {:error, :invalid_key} = Settings.put("Appearance Theme", "dark")
    assert {:error, :invalid_scope} = Settings.put("appearance.theme", "dark", scope: :user)
    assert {:error, :invalid_value} = Settings.put("runtime.function", fn -> :ok end)

    assert {:error, :invalid_schema_version} =
             Settings.put("models.default", "openai:gpt-6-luna", schema_version: 0)
  end

  test "validates option, identifier, and audit fields at the boundary" do
    for options <- [:invalid, [{:scope, :system}, :invalid]] do
      assert {:error, :invalid_options} = Settings.put("appearance.theme", "dark", options)
      assert {:error, :invalid_options} = Settings.get("appearance.theme", options)
      assert {:error, :invalid_options} = Settings.resolve("appearance.theme", options)
      assert {:error, :invalid_options} = Settings.list(options)
      assert {:error, :invalid_options} = Settings.delete("appearance.theme", options)
    end

    assert {:error, :invalid_options} =
             Settings.put_for_user("user-1", "appearance.theme", "dark", :invalid)

    assert {:error, :invalid_options} =
             Settings.resolve_for_user("user-1", "appearance.theme", :invalid)

    for invalid_user_id <- [nil, 123, :user] do
      assert {:error, :invalid_scope} =
               Settings.put_for_user(invalid_user_id, "appearance.theme", "dark")

      assert {:error, :invalid_scope} =
               Settings.get_for_user(invalid_user_id, "appearance.theme")

      assert {:error, :invalid_scope} =
               Settings.resolve_for_user(invalid_user_id, "appearance.theme")

      assert {:error, :invalid_scope} = Settings.list_for_user(invalid_user_id)

      assert {:error, :invalid_scope} =
               Settings.delete_for_user(invalid_user_id, "appearance.theme")

      assert {:error, :invalid_scope} = Settings.delete_all_for_user(invalid_user_id)
    end

    assert {:error, :invalid_key} = Settings.put("", "dark")
    assert {:error, :invalid_key} = Settings.put(String.duplicate("a", 256), "dark")

    assert {:error, :invalid_scope} =
             Settings.put("appearance.theme", "dark", scope: {:user, "  "})

    assert {:error, :invalid_scope} =
             Settings.put("appearance.theme", "dark", scope: {:user, String.duplicate("u", 256)})

    assert {:error, :invalid_updated_by} =
             Settings.put("appearance.theme", "dark", updated_by: :owner)

    assert {:error, :invalid_updated_by} =
             Settings.put("appearance.theme", "dark", updated_by: "  ")

    assert {:error, :invalid_updated_by} =
             Settings.put("appearance.theme", "dark", updated_by: String.duplicate("u", 256))

    assert {:error, :invalid_schema_version} =
             Settings.put("appearance.theme", "dark", schema_version: "1")
  end

  test "rejects a JSON value above the storage limit" do
    assert {:error, :invalid_value} =
             Settings.put("large.value", String.duplicate("x", 1_000_000))
  end

  test "supports an explicit resolution default" do
    Mimic.expect(Ash, :read_one, 2, fn %Ash.Query{resource: Setting}, opts ->
      assert opts == [domain: Domain, authorize?: false]
      {:ok, nil}
    end)

    assert {:ok, "openai:gpt-6-luna"} =
             Settings.resolve("models.default", default: "openai:gpt-6-luna")

    assert {:error, :setting_not_found} = Settings.resolve("models.default")
  end

  test "uses the user value before the system value and fails closed on damaged data" do
    key = "appearance.theme"
    user = %Setting{key: key, value: %{"value" => "dark"}}
    system = %Setting{key: key, value: %{"value" => "light"}}

    expect(Ash, :read_one, fn query, _opts ->
      assert inspect(query.filter) =~ "owner"
      {:ok, user}
    end)

    assert Settings.resolve_for_user("owner", key) == {:ok, "dark"}

    expect(Ash, :read_one, fn _query, _opts -> {:ok, nil} end)

    expect(Ash, :read_one, fn query, _opts ->
      assert inspect(query.filter) =~ "global"
      {:ok, system}
    end)

    assert Settings.resolve_for_user("owner", key) == {:ok, "light"}

    expect(Ash, :read_one, fn _query, _opts ->
      {:ok, %{user | value: %{"damaged" => "ignore"}}}
    end)

    assert Settings.get_for_user("owner", key) == {:error, :settings_storage_error}

    expect(Ash, :read_one, fn _query, _opts -> {:error, :offline} end)

    assert Settings.resolve_for_user("owner", key, default: "fallback") ==
             {:error, :settings_storage_error}

    expect(Ash, :read_one, fn _query, _opts -> {:ok, %{system | value: %{}}} end)
    assert Settings.resolve(key, default: "fallback") == {:error, :settings_storage_error}
  end

  test "decodes all listed values and returns no partial map for a damaged scope" do
    theme = %Setting{key: "appearance.theme", value: %{"value" => "dark"}}
    language = %Setting{key: "appearance.language", value: %{"value" => "en"}}

    expect(Ash, :read, fn query, _opts ->
      assert query.sort == [key: :asc]
      assert inspect(query.filter) =~ "owner"
      {:ok, [theme, language]}
    end)

    assert Settings.list_for_user("owner") ==
             {:ok, %{"appearance.theme" => "dark", "appearance.language" => "en"}}

    expect(Ash, :read, fn _query, _opts -> {:ok, [theme, %{language | value: %{}}]} end)
    assert Settings.list() == {:error, :settings_storage_error}
  end

  test "limits deletions to one scope and reports a failed bulk write" do
    expect(Ash, :bulk_destroy, fn query, :destroy, %{}, opts ->
      assert opts == [domain: Domain, authorize?: false]
      assert inspect(query.filter) =~ "owner"
      assert inspect(query.filter) =~ "appearance.theme"
      %Ash.BulkResult{status: :success}
    end)

    expect(Ash, :bulk_destroy, fn query, :destroy, %{}, _opts ->
      assert inspect(query.filter) =~ "owner"
      refute inspect(query.filter) =~ "appearance.theme"
      %Ash.BulkResult{status: :partial_success}
    end)

    assert :ok = Settings.delete_for_user("owner", "appearance.theme")
    assert Settings.delete_all_for_user("owner") == {:error, :settings_storage_error}
  end
end
