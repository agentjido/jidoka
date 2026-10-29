defmodule Jidoka.SettingsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Settings
  alias Jidoka.Accounts.{Scope, User}
  alias Jidoka.Inference
  alias Jidoka.Inference.{Configuration, Selection}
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

  test "accepts an authenticated scope for user settings" do
    scope = %Scope{user: struct(User, id: "user-1"), profile: :desktop}

    assert :ok = Settings.put("appearance.theme", "system")
    assert :ok = Settings.put_for_user(scope, "appearance.theme", "dark")
    assert {:ok, "dark"} = Settings.get_for_user(scope, "appearance.theme")
    assert {:ok, "dark"} = Settings.resolve_for_user(scope, "appearance.theme")
    assert {:ok, %{"appearance.theme" => "dark"}} = Settings.list_for_user(scope)
    assert :ok = Settings.delete_for_user(scope, "appearance.theme")
    assert {:ok, "system"} = Settings.resolve_for_user(scope, "appearance.theme")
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

  test "Inference owns persistent model role selections" do
    assert :ok =
             Inference.configure_model(:default, "anthropic:claude-haiku-4-5",
               available_models: fn _opts -> ["anthropic:claude-haiku-4-5"] end
             )

    assert {:ok, "anthropic:claude-haiku-4-5"} = Inference.configured_model(:default)
    assert {:ok, "anthropic:claude-haiku-4-5"} = Settings.get("models.default")
  end

  test "model configuration default APIs use persistent settings" do
    original_aliases = Application.get_env(:jido_ai, :model_aliases)

    on_exit(fn ->
      if is_nil(original_aliases),
        do: Application.delete_env(:jido_ai, :model_aliases),
        else: Application.put_env(:jido_ai, :model_aliases, original_aliases)
    end)

    Application.put_env(:jido_ai, :model_aliases, %{
      123 => "openai:ignored",
      default: "openai:gpt-6-luna",
      invalid: :not_a_model
    })

    assert Configuration.models()["default"] == "openai:gpt-6-luna"
    assert {:ok, "openai:gpt-6-luna"} = Configuration.fetch(:default)
    assert :ok = Configuration.put(:capable, "openai:gpt-6.1-terra")
    assert {:error, :invalid_model} = Configuration.put(:capable, :invalid)

    assert {:error, :model_unavailable} =
             Selection.put(:default, "provider-that-does-not-exist:model")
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
    assert {:error, :invalid_value} = Settings.put("appearance.theme", "dark", :invalid)
    assert {:error, :invalid_scope} = Settings.get("appearance.theme", :invalid)
    assert {:error, :invalid_scope} = Settings.resolve("appearance.theme", :invalid)
    assert {:error, :invalid_scope} = Settings.list(:invalid)
    assert {:error, :invalid_scope} = Settings.delete("appearance.theme", :invalid)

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

  test "the closed store normalizes persistence validation failures" do
    assert {:error, :settings_storage_error} = Store.put(%{})

    assert :ok = Settings.put("appearance.theme", "dark")
    assert {:ok, setting} = Store.get(:system, "global", "appearance.theme")
    assert :ok = Store.delete(setting)
    assert {:error, :settings_storage_error} = Store.delete(setting)
  end
end
