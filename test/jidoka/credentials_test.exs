defmodule Jidoka.Inference.CredentialsTest do
  use Jidoka.StorageCase, async: false

  import Bitwise
  import Mimic

  alias Jidoka.Inference
  alias Jidoka.Inference.Credentials
  alias Jidoka.Inference.Credentials.{Domain, ProviderCredential}
  alias Jidoka.Inference.Scanner
  alias Jidoka.Vault

  setup :verify_on_exit!

  setup do
    providers = Inference.provider_statuses()

    original_environment =
      for %{env_var: name} <- providers,
          is_binary(name),
          into: %{},
          do: {name, System.get_env(name)}

    Enum.each(original_environment, fn {name, _value} -> System.delete_env(name) end)

    original_req_llm =
      Map.new(providers, fn provider ->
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

  test "encrypts a stored provider key and supplies it on Jidoka requests without changing host configuration" do
    api_key = "sk-test-openai-secret"

    assert :ok = Inference.put_provider_credential("openai", api_key)
    Application.put_env(:req_llm, :openai_api_key, "host-key")
    assert [api_key: ^api_key] = Credentials.request_options("openai:gpt-4o-mini", [])

    assert [api_key: "explicit-key"] =
             Credentials.request_options("openai:gpt-4o-mini", api_key: "explicit-key")

    assert {:ok, "host-key", :application} = ReqLLM.Keys.get(:openai)

    assert %{source: :stored} =
             Enum.find(Inference.provider_statuses(), &(&1.id == :openai))

    assert {:ok, credential} =
             Ash.get(ProviderCredential, :openai, domain: Domain, authorize?: false)

    assert %Ash.NotLoaded{} = credential.api_key

    assert {:ok, credential} = Ash.load(credential, :api_key, domain: Domain)
    assert credential.api_key == api_key

    assert %{rows: [[encrypted]]} =
             Ecto.Adapters.SQL.query!(
               Jidoka.Storage.repo(),
               "SELECT encrypted_api_key FROM jidoka_provider_credentials WHERE provider = 'openai'",
               []
             )

    assert encrypted != api_key
    assert :binary.match(encrypted, api_key) == :nomatch

    assert :ok = Inference.delete_provider_credential("openai")
    assert [] = Credentials.request_options("openai:gpt-4o-mini", [])
    assert {:ok, "host-key", :application} = ReqLLM.Keys.get(:openai)
  end

  test "a process environment key has priority over a stored key" do
    env_var = "GROQ_API_KEY"
    original = System.get_env(env_var)
    System.put_env(env_var, "system-groq-key")

    on_exit(fn -> restore_env(env_var, original) end)

    assert :ok = Inference.put_provider_credential("groq", "stored-groq-key")
    assert {:ok, "system-groq-key", :system} = ReqLLM.Keys.get(:groq)

    assert %{source: :environment} =
             Enum.find(Inference.provider_statuses(), &(&1.id == :groq))
  end

  test "startup checks the saved keys without setting global provider keys" do
    assert :ok = Inference.put_provider_credential("openai", "stored-openai-key")
    assert :ok = Inference.put_provider_credential("anthropic", "stored-anthropic-key")

    Application.delete_env(:req_llm, ReqLLM.Keys.config_key(:openai))
    Application.delete_env(:req_llm, ReqLLM.Keys.config_key(:anthropic))

    assert :ok = Inference.sync_credentials()
    assert "stored-openai-key" = Credentials.discovery_key(:openai)
    assert "stored-anthropic-key" = Credentials.discovery_key(:anthropic)
    assert {:error, _message} = ReqLLM.Keys.get(:openai)
    assert {:error, _message} = ReqLLM.Keys.get(:anthropic)
  end

  test "imports process environment keys into the encrypted vault" do
    openai = "environment-openai-key"
    groq = "environment-groq-key"
    System.put_env("OPENAI_API_KEY", openai)
    System.put_env("GROQ_API_KEY", groq)

    assert {:ok, [:groq, :openai]} = Inference.import_environment_credentials()

    assert {:ok, openai_credential} =
             Ash.get(ProviderCredential, :openai, domain: Domain, authorize?: false)

    assert {:ok, openai_credential} =
             Ash.load(openai_credential, :api_key, domain: Domain)

    assert openai_credential.api_key == openai
    assert {:ok, ^openai, :system} = ReqLLM.Keys.get(:openai)

    assert %{rows: rows} =
             Ecto.Adapters.SQL.query!(
               Jidoka.Storage.repo(),
               "SELECT encrypted_api_key FROM jidoka_provider_credentials",
               []
             )

    refute Enum.any?(rows, fn [encrypted] ->
             :binary.match(encrypted, openai) != :nomatch or
               :binary.match(encrypted, groq) != :nomatch
           end)
  end

  test "returns the keys already imported when a later write fails" do
    System.put_env("ANTHROPIC_API_KEY", "first-environment-key")
    System.put_env("GROQ_API_KEY", "second-environment-key")

    expect(Ash, :create, 2, fn
      %Ash.Changeset{resource: ProviderCredential, attributes: %{provider: :anthropic}} =
          changeset,
      opts ->
        call_original(Ash, :create, [changeset, opts])

      %Ash.Changeset{resource: ProviderCredential, attributes: %{provider: :groq}}, _opts ->
        {:error, :storage_unavailable}
    end)

    assert {:error, {:import_failed, :groq, :storage_unavailable, [:anthropic]}} =
             Inference.import_environment_credentials()

    assert {:ok, [_row]} = Ash.read(ProviderCredential, domain: Domain, authorize?: false)
  end

  test "uses the LLMDB catalog for supported remote providers" do
    assert provider = Enum.find(Inference.provider_statuses(), &(&1.id == :mistral))
    assert provider.name == "Mistral"
    assert provider.model_count > 0
  end

  test "uses provider-declared credentials for hosted and local adapters" do
    statuses = Map.new(Inference.provider_statuses(), &{&1.id, &1})

    assert %{env_var: "AZURE_API_KEY"} = statuses.azure
    assert %{env_var: "LMSTUDIO_API_KEY"} = statuses.lmstudio
    assert %{env_var: "COPILOT_GITHUB_TOKEN"} = statuses.github_copilot
    refute Map.has_key?(statuses, :ollama)
    refute Map.has_key?(statuses, :amazon_bedrock)

    assert :ok = Inference.put_provider_credential("lmstudio", "local-key")
    assert "local-key" = Credentials.discovery_key(:lmstudio)
  end

  test "keeps a saved vLLM key separate from the shared OpenAI environment variable" do
    System.put_env("OPENAI_API_KEY", "hosted-key")

    local_llm = %{id: :vllm, url: "http://localhost/v1/models", list: "data", id_key: "id"}
    caller = self()

    scan = fn ->
      Scanner.scan(:local,
        local_llms: [local_llm],
        http_get: fn _url, opts ->
          send(caller, {:scan_auth, opts[:auth]})
          {:ok, %{status: 200, body: %{"data" => [%{"id" => "custom-model"}]}}}
        end
      )
    end

    scan.()
    assert_received {:scan_auth, nil}

    assert :ok = Inference.put_provider_credential("vllm", "local-key")
    assert {:ok, [:openai]} = Inference.import_environment_credentials()
    assert "local-key" = Credentials.discovery_key(:vllm)
    assert {:ok, "hosted-key", :system} = ReqLLM.Keys.get(:openai)

    assert %{local_llms: [%{id: :vllm, ready: true, models: ["custom-model"]}]} = scan.()
    assert_received {:scan_auth, {:bearer, "local-key"}}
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
    assert {:error, :empty_api_key} = Inference.put_provider_credential("openai", "   ")

    assert {:error, :unsupported_provider} =
             Inference.put_provider_credential("unsupported", "secret")

    assert {:error, :unsupported_provider} = Inference.delete_provider_credential("unsupported")
    assert {:error, :unsupported_provider} = Inference.delete_provider_credential(:openai)
    assert :ok = Inference.sync_credentials()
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
