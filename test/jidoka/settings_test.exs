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

  test "resolves a user override before the system setting" do
    assert :ok = Settings.put("appearance.theme", "system")
    assert :ok = Settings.put_for_user("user-1", "appearance.theme", "dark")
    assert {:ok, "dark"} = Settings.get_for_user("user-1", "appearance.theme")
    assert {:ok, "dark"} = Settings.resolve("appearance.theme", user_id: "user-1")
    assert {:ok, "dark"} = Settings.resolve_for_user("user-1", "appearance.theme")
    assert {:ok, "system"} = Settings.resolve("appearance.theme", user_id: "user-2")
    assert {:ok, "system"} = Settings.resolve("appearance.theme")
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

  test "Inference owns persistent model aliases" do
    assert :ok = Inference.configure_model(:default, "anthropic:claude-haiku-4-5")
    assert {:ok, %{"default" => "anthropic:claude-haiku-4-5"}} = Inference.list_model_aliases()
    assert {:ok, "anthropic:claude-haiku-4-5"} = Settings.get("models.default")
  end

  test "stores a JSON value at the storage limit" do
    value_at_limit = String.duplicate("x", 999_998)
    assert :ok = Settings.put("large.valid", value_at_limit)
    assert {:ok, ^value_at_limit} = Settings.get("large.valid")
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
