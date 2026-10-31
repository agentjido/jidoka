defmodule Jidoka.SettingsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Settings
  alias Jidoka.Inference
  alias Jidoka.Settings.{Domain, Setting, Store}

  test "stores system settings under canonical string keys" do
    assert :ok =
             Settings.put("models.default", %{
               provider: "openai",
               model: "openai:gpt-6-luna"
             })

    assert {:ok,
            %{
              "provider" => "openai",
              "model" => "openai:gpt-6-luna"
            }} = Settings.get("models.default")

    assert {:ok, [setting]} = Ash.read(Setting, domain: Domain, authorize?: false)
    assert setting.key == "models.default"
    assert setting.scope_type == :system
    assert setting.scope_id == "global"
  end

  test "keeps user values separate and resolves the user override first" do
    assert :ok = Settings.put("appearance.theme", "system")
    assert :ok = Settings.put("appearance.theme", "dark", scope: {:user, "user-1"})

    assert {:ok, "dark"} = Settings.resolve("appearance.theme", user_id: "user-1")
    assert {:ok, "system"} = Settings.resolve("appearance.theme", user_id: "user-2")
    assert {:ok, "system"} = Settings.resolve("appearance.theme")
  end

  test "accepts a stable user ID for user settings" do
    assert :ok = Settings.put("appearance.theme", "system")
    assert :ok = Settings.put_for_user("user-1", "appearance.theme", "dark")
    assert {:ok, "dark"} = Settings.get_for_user("user-1", "appearance.theme")
    assert {:ok, "dark"} = Settings.resolve_for_user("user-1", "appearance.theme")
    assert {:ok, %{"appearance.theme" => "dark"}} = Settings.list_for_user("user-1")
    assert :ok = Settings.delete_for_user("user-1", "appearance.theme")
    assert {:ok, "system"} = Settings.resolve_for_user("user-1", "appearance.theme")
  end

  test "deletes all settings for one user without changing other scopes" do
    assert :ok = Settings.put("appearance.theme", "system")
    assert :ok = Settings.put_for_user("user-1", "appearance.theme", "dark")
    assert :ok = Settings.put_for_user("user-1", "appearance.compact", true)
    assert :ok = Settings.put_for_user("user-2", "appearance.theme", "light")

    assert :ok = Settings.delete_all_for_user(" user-1 ")
    assert :ok = Settings.delete_all_for_user("user-1")
    assert {:ok, %{}} = Settings.list_for_user("user-1")
    assert {:ok, %{"appearance.theme" => "light"}} = Settings.list_for_user("user-2")
    assert {:ok, "system"} = Settings.get("appearance.theme")
  end

  test "upserts one scope and key without creating duplicate records" do
    assert :ok = Settings.put("models.default", "openai:gpt-6-luna")

    assert :ok =
             Settings.put("models.default", "openai:gpt-6.1-sol",
               schema_version: 2,
               updated_by: "owner-1"
             )

    assert {:ok, "openai:gpt-6.1-sol"} = Settings.get("models.default")
    assert {:ok, [setting]} = Ash.read(Setting, domain: Domain, authorize?: false)
    assert setting.schema_version == 2
    assert setting.updated_by == "owner-1"

    action = Ash.Resource.Info.action(Setting, :put)
    assert action.upsert?
    assert action.upsert_identity == :unique_scope_key
    assert action.upsert_fields == [:value, :schema_version, :updated_by]
    refute Ash.Resource.Info.action(Setting, :replace)
  end

  test "lists and deletes one settings scope" do
    assert :ok = Settings.put("models.default", "openai:gpt-6-luna")
    assert :ok = Settings.put("appearance.compact", false)
    assert :ok = Settings.put("appearance.theme", "dark", scope: {:user, "user-1"})

    assert {:ok,
            %{
              "models.default" => "openai:gpt-6-luna",
              "appearance.compact" => false
            }} = Settings.list()

    assert :ok = Settings.delete("models.default")
    assert :ok = Settings.delete("models.default")
    assert {:error, :setting_not_found} = Settings.get("models.default")
  end

  test "supports an explicit resolution default" do
    assert {:ok, "openai:gpt-6-luna"} =
             Settings.resolve("models.default", default: "openai:gpt-6-luna")

    assert {:error, :setting_not_found} = Settings.resolve("models.default")
  end

  test "Inference owns persistent model role selections" do
    assert :ok =
             Inference.configure_model(:default, "anthropic:claude-haiku-4-5",
               available_models: fn _opts -> ["anthropic:claude-haiku-4-5"] end
             )

    assert {:ok, "anthropic:claude-haiku-4-5"} = Inference.configured_model(:default)
    assert {:ok, "anthropic:claude-haiku-4-5"} = Settings.get("models.default")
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
    value_at_limit = String.duplicate("x", 999_998)
    assert :ok = Settings.put("large.valid", value_at_limit)
    assert {:ok, ^value_at_limit} = Settings.get("large.valid")

    assert {:error, :invalid_value} =
             Settings.put("large.value", String.duplicate("x", 1_000_000))
  end

  test "returns a storage error for a damaged value envelope without using a fallback" do
    assert :ok =
             Store.put(%{
               scope_type: :system,
               scope_id: "global",
               key: "damaged.system",
               value: %{"unexpected" => true},
               schema_version: 1,
               updated_by: nil
             })

    assert :ok =
             Store.put(%{
               scope_type: :user,
               scope_id: "user-1",
               key: "damaged.user",
               value: %{"unexpected" => true},
               schema_version: 1,
               updated_by: nil
             })

    assert {:error, :settings_storage_error} = Settings.get("damaged.system")
    assert {:error, :settings_storage_error} = Settings.list()

    assert {:error, :settings_storage_error} =
             Settings.resolve("damaged.system", default: "do-not-use")

    assert {:error, :settings_storage_error} =
             Settings.resolve("damaged.user", user_id: "user-1", default: "do-not-use")
  end

  test "the closed store normalizes persistence validation failures" do
    assert {:error, :settings_storage_error} = Store.put(%{})
    assert {:error, :settings_storage_error} = Store.get(self(), "global", "appearance.theme")
    assert {:error, :settings_storage_error} = Store.list(self(), "global")
    assert {:error, :settings_storage_error} = Store.delete(self(), "global", "appearance.theme")

    assert :ok = Settings.put("appearance.theme", "dark")
    assert {:ok, %Setting{}} = Store.get(:system, "global", "appearance.theme")
    assert :ok = Store.delete(:system, "global", "appearance.theme")
    assert :ok = Store.delete(:system, "global", "appearance.theme")
  end
end
