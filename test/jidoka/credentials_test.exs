defmodule Jidoka.Inference.CredentialsTest do
  use Jidoka.StorageCase, async: false

  import Bitwise

  alias Jidoka.Inference.Credentials
  alias Jidoka.Inference.Credentials.{Domain, ProviderCredential}
  alias Jidoka.Vault

  setup do
    original_environment =
      Map.new(Credentials.providers(), fn provider ->
        {provider.env_var, System.get_env(provider.env_var)}
      end)

    Enum.each(original_environment, fn {name, _value} -> System.delete_env(name) end)

    original_req_llm =
      Map.new(Credentials.providers(), fn provider ->
        key = ReqLLM.Keys.config_key(provider.id)
        {key, Application.get_env(:req_llm, key)}
      end)

    Enum.each(original_req_llm, fn {key, _value} ->
      Application.delete_env(:req_llm, key)
    end)

    on_exit(fn ->
      Enum.each(original_environment, fn {name, value} -> restore_env(name, value) end)

      Enum.each(original_req_llm, fn
        {key, nil} -> Application.delete_env(:req_llm, key)
        {key, value} -> Application.put_env(:req_llm, key, value)
      end)
    end)

    :ok
  end

  test "encrypts a stored provider key and loads it into ReqLLM" do
    api_key = "sk-test-openai-secret"

    assert :ok = Credentials.put(:openai, api_key)
    assert {:ok, ^api_key, :application} = ReqLLM.Keys.get(:openai)

    assert %{source: :stored} =
             Enum.find(Credentials.statuses(), &(&1.id == :openai))

    assert {:ok, credential} =
             Ash.get(ProviderCredential, :openai, domain: Domain, authorize?: false)

    assert %Ash.NotLoaded{} = credential.api_key

    assert {:ok, credential} = Ash.load(credential, :api_key, domain: Domain)
    assert credential.api_key == api_key

    assert %{rows: [[encrypted]]} =
             Ecto.Adapters.SQL.query!(
               Jidoka.Storage.Database.repo(),
               "SELECT encrypted_api_key FROM jidoka_provider_credentials WHERE provider = 'openai'",
               []
             )

    assert encrypted != api_key
    assert :binary.match(encrypted, api_key) == :nomatch

    assert :ok = Credentials.delete(:openai)
    assert {:error, _message} = ReqLLM.Keys.get(:openai)
  end

  test "a process environment key has priority over a stored key" do
    env_var = "GROQ_API_KEY"
    original = System.get_env(env_var)
    System.put_env(env_var, "system-groq-key")

    on_exit(fn -> restore_env(env_var, original) end)

    assert :ok = Credentials.put(:groq, "stored-groq-key")
    assert {:ok, "system-groq-key", :system} = ReqLLM.Keys.get(:groq)

    assert %{source: :environment} =
             Enum.find(Credentials.statuses(), &(&1.id == :groq))
  end

  test "sync reloads all stored keys from one vault snapshot" do
    assert :ok = Credentials.put(:openai, "stored-openai-key")
    assert :ok = Credentials.put(:anthropic, "stored-anthropic-key")

    Application.delete_env(:req_llm, ReqLLM.Keys.config_key(:openai))
    Application.delete_env(:req_llm, ReqLLM.Keys.config_key(:anthropic))

    assert :ok = Credentials.sync()
    assert {:ok, "stored-openai-key", :application} = ReqLLM.Keys.get(:openai)
    assert {:ok, "stored-anthropic-key", :application} = ReqLLM.Keys.get(:anthropic)
  end

  test "imports process environment keys into the encrypted vault" do
    openai = "environment-openai-key"
    groq = "environment-groq-key"
    System.put_env("OPENAI_API_KEY", openai)
    System.put_env("GROQ_API_KEY", groq)

    assert {:ok, imported} = Credentials.import_environment()
    assert :openai in imported
    assert :groq in imported

    assert {:ok, openai_credential} =
             Ash.get(ProviderCredential, :openai, domain: Domain, authorize?: false)

    assert {:ok, openai_credential} =
             Ash.load(openai_credential, :api_key, domain: Domain)

    assert openai_credential.api_key == openai
    assert {:ok, ^openai, :system} = ReqLLM.Keys.get(:openai)

    assert %{rows: rows} =
             Ecto.Adapters.SQL.query!(
               Jidoka.Storage.Database.repo(),
               "SELECT encrypted_api_key FROM jidoka_provider_credentials",
               []
             )

    refute Enum.any?(rows, fn [encrypted] ->
             :binary.match(encrypted, openai) != :nomatch or
               :binary.match(encrypted, groq) != :nomatch
           end)
  end

  test "uses the LLMDB catalog for supported remote providers" do
    assert {:ok, provider} = Credentials.fetch_provider("mistral")
    assert provider.name == "Mistral"
    assert provider.model_count > 0
    assert {:error, :unsupported_provider} = Credentials.fetch_provider("not-a-provider")
  end

  test "the vault rejects modified ciphertext and stays available" do
    ciphertext = Vault.encrypt!("sensitive value")
    last = byte_size(ciphertext) - 1
    <<prefix::binary-size(^last), byte>> = ciphertext
    modified = prefix <> <<bxor(byte, 1)>>

    assert_raise ArgumentError, "credential ciphertext authentication failed", fn ->
      Vault.decrypt!(modified)
    end

    assert Process.alive?(Process.whereis(Vault))
    assert Vault.decrypt!(Vault.encrypt!("next value")) == "next value"
  end

  test "creates one reusable user-only file vault key" do
    data_root =
      Path.join(System.tmp_dir!(), "jidoka-vault-#{System.unique_integer([:positive])}")

    on_exit(fn -> File.rm_rf(data_root) end)

    assert {:ok, key} = Vault.load_or_create_key(data_root)
    assert byte_size(key) == 32
    assert {:ok, ^key} = Vault.load_or_create_key(data_root)

    if :os.type() != {:win32, :nt} do
      assert {:ok, stat} = File.stat(Vault.key_path(data_root))
      assert band(stat.mode, 0o777) == 0o600
    end
  end

  test "loads the vault key from runtime configuration" do
    key = :crypto.strong_rand_bytes(32)

    assert {:ok, ^key} = Vault.init(target: :desktop, key: key)
  end

  test "rejects invalid credential inputs and synchronizes an empty vault" do
    assert {:error, :empty_api_key} = Credentials.put(:openai, "   ")
    assert {:error, :unsupported_provider} = Credentials.put(:unsupported, "secret")
    assert {:error, :unsupported_provider} = Credentials.delete(:unsupported)
    assert :ok = Credentials.sync()
  end

  test "rejects unsupported ciphertext and invalid vault keys" do
    assert_raise ArgumentError, "unsupported credential ciphertext", fn ->
      Vault.decrypt!(<<0, 1, 2>>)
    end

    assert {:stop, :jidoka_vault_key_invalid} = Vault.init(key: "too short")

    original_config = Application.get_env(:jidoka, Vault)
    Application.delete_env(:jidoka, Vault)

    on_exit(fn ->
      if original_config,
        do: Application.put_env(:jidoka, Vault, original_config),
        else: Application.delete_env(:jidoka, Vault)
    end)

    assert {:stop, :jidoka_vault_key_missing} = Vault.init(target: :server)
  end

  test "rejects an invalid key file and an unusable data root" do
    root =
      Path.join(System.tmp_dir!(), "jidoka-vault-invalid-#{System.unique_integer([:positive])}")

    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf(root) end)

    File.write!(Vault.key_path(root), "not a vault key")
    assert {:error, :jidoka_vault_key_invalid} = Vault.load_or_create_key(root)

    root_file = root <> "-file"
    File.write!(root_file, "not a directory")
    on_exit(fn -> File.rm(root_file) end)

    assert {:error, {:vault_key_directory_failed, _reason}} =
             Vault.load_or_create_key(root_file)
  end

  test "requires the menu app to supply the Keychain key on macOS" do
    if :os.type() == {:unix, :darwin} do
      original_config = Application.get_env(:jidoka, Vault)

      Application.delete_env(:jidoka, Vault)

      on_exit(fn ->
        if original_config,
          do: Application.put_env(:jidoka, Vault, original_config),
          else: Application.delete_env(:jidoka, Vault)
      end)

      assert {:stop, :jidoka_keychain_key_missing} = Vault.init(target: :desktop)
    end
  end

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)
end
