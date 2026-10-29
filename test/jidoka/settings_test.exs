defmodule Jidoka.SettingsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Settings
  alias Jidoka.Settings.{Domain, Setting}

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
    assert :ok = Settings.put("privacy.analytics.enabled", false)
    assert :ok = Settings.put("appearance.theme", "dark", scope: {:user, "user-1"})

    assert {:ok,
            %{
              "models.default" => "openai:gpt-6-luna",
              "privacy.analytics.enabled" => false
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

  test "rejects non-string keys, invalid scopes, and non-JSON values" do
    assert {:error, :invalid_key} = Settings.put(:theme, "dark")
    assert {:error, :invalid_key} = Settings.put("Appearance Theme", "dark")
    assert {:error, :invalid_scope} = Settings.put("appearance.theme", "dark", scope: :user)
    assert {:error, :invalid_value} = Settings.put("runtime.function", fn -> :ok end)

    assert {:error, :invalid_schema_version} =
             Settings.put("models.default", "openai:gpt-6-luna", schema_version: 0)
  end
end
