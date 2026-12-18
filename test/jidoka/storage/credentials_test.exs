defmodule Jidoka.Storage.CredentialsTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Ecto.Adapters.SQL
  alias Jidoka.Storage.{Credentials, S3}
  alias Jidoka.Storage.Credentials.Credential

  @names [
    "JIDOKA_S3_ACCESS_KEY_ID",
    "JIDOKA_S3_SECRET_ACCESS_KEY",
    "JIDOKA_S3_SESSION_TOKEN",
    "AWS_ACCESS_KEY_ID",
    "AWS_SECRET_ACCESS_KEY",
    "AWS_SESSION_TOKEN"
  ]

  setup tags do
    unless tags[:unit], do: Jidoka.StorageCase.setup_sandbox(tags)

    original = Map.new(@names, &{&1, System.get_env(&1)})
    original_s3 = Application.get_env(:jidoka, S3)
    Enum.each(@names, &System.delete_env/1)

    on_exit(fn ->
      Enum.each(original, fn
        {name, nil} -> System.delete_env(name)
        {name, value} -> System.put_env(name, value)
      end)

      if original_s3 do
        Application.put_env(:jidoka, S3, original_s3)
      else
        Application.delete_env(:jidoka, S3)
      end
    end)

    :ok
  end

  test "imports S3 credentials into the encrypted vault and clears the environment" do
    access_key_id = "desktop-access"
    secret_access_key = "desktop-secret"
    session_token = "desktop-session"
    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", access_key_id)
    System.put_env("JIDOKA_S3_SECRET_ACCESS_KEY", secret_access_key)
    System.put_env("JIDOKA_S3_SESSION_TOKEN", session_token)
    System.put_env("AWS_ACCESS_KEY_ID", "shared-access")
    System.put_env("AWS_SECRET_ACCESS_KEY", "shared-secret")
    System.put_env("AWS_SESSION_TOKEN", "shared-session")

    assert :ok = Credentials.sync(enabled: true, environment: :standalone)

    assert {:ok,
            %{
              access_key_id: ^access_key_id,
              secret_access_key: ^secret_access_key,
              session_token: ^session_token
            }} =
             Credentials.fetch()

    assert is_nil(System.get_env("JIDOKA_S3_ACCESS_KEY_ID"))
    assert is_nil(System.get_env("JIDOKA_S3_SECRET_ACCESS_KEY"))
    assert is_nil(System.get_env("JIDOKA_S3_SESSION_TOKEN"))
    assert System.get_env("AWS_ACCESS_KEY_ID") == "shared-access"
    assert System.get_env("AWS_SECRET_ACCESS_KEY") == "shared-secret"
    assert System.get_env("AWS_SESSION_TOKEN") == "shared-session"

    assert %{rows: [[encrypted_access, encrypted_secret, encrypted_session]]} =
             SQL.query!(
               Jidoka.Storage.repo(),
               """
               SELECT encrypted_access_key_id, encrypted_secret_access_key,
                      encrypted_session_token
               FROM jidoka_storage_credentials
               WHERE name = 'object_store'
               """,
               []
             )

    refute :binary.match(encrypted_access, access_key_id) != :nomatch
    refute :binary.match(encrypted_secret, secret_access_key) != :nomatch
    refute :binary.match(encrypted_session, session_token) != :nomatch
  end

  @tag :unit
  test "requires a complete bootstrap credential" do
    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", "partial")

    assert {:error, :object_store_credentials_incomplete} =
             Credentials.sync(enabled: true)
  end

  @tag :unit
  test "does not combine Jidoka and AWS credential families" do
    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", "jidoka-access")
    System.put_env("AWS_ACCESS_KEY_ID", "aws-access")
    System.put_env("AWS_SECRET_ACCESS_KEY", "aws-secret")

    assert {:error, :object_store_credentials_incomplete} =
             Credentials.sync(enabled: true)

    assert System.get_env("JIDOKA_S3_ACCESS_KEY_ID") == "jidoka-access"
    assert System.get_env("AWS_ACCESS_KEY_ID") == "aws-access"
    assert System.get_env("AWS_SECRET_ACCESS_KEY") == "aws-secret"
  end

  @tag :unit
  test "does not require credentials when object storage is local" do
    assert :ok = Credentials.sync(enabled: false)
  end

  @tag :unit
  test "imports AWS fallback credentials and clears only consumed values" do
    System.put_env("AWS_ACCESS_KEY_ID", "aws-access")
    System.put_env("AWS_SECRET_ACCESS_KEY", "aws-secret")

    expect_stored_credentials("aws-access", "aws-secret", nil)
    assert :ok = Credentials.sync(enabled: true, environment: :standalone)

    assert is_nil(System.get_env("AWS_ACCESS_KEY_ID"))
    assert is_nil(System.get_env("AWS_SECRET_ACCESS_KEY"))
  end

  @tag :unit
  test "shared runtime preserves both credential families" do
    System.put_env("AWS_ACCESS_KEY_ID", "host-access")
    System.put_env("AWS_SECRET_ACCESS_KEY", "host-secret")
    expect(Ash, :get, fn Credential, :object_store, _ -> {:ok, nil} end)
    assert {:error, :object_store_credentials_missing} = Credentials.sync(enabled: true)

    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", "jidoka-access")
    System.put_env("JIDOKA_S3_SECRET_ACCESS_KEY", "jidoka-secret")
    expect_stored_credentials("jidoka-access", "jidoka-secret", nil)
    assert :ok = Credentials.sync(enabled: true)
    assert System.get_env("AWS_SECRET_ACCESS_KEY") == "host-secret"
    assert System.get_env("JIDOKA_S3_SECRET_ACCESS_KEY") == "jidoka-secret"
  end

  @tag :unit
  test "uses stored credentials when the environment is empty" do
    expect(Ash, :get, fn Credential, :object_store, _ -> {:ok, %Credential{}} end)
    assert :ok = Credentials.sync(enabled: true)
  end

  test "atomically replaces stored credentials" do
    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", "first-access")
    System.put_env("JIDOKA_S3_SECRET_ACCESS_KEY", "first-secret")
    assert :ok = Credentials.sync(enabled: true)

    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", "second-access")
    System.put_env("JIDOKA_S3_SECRET_ACCESS_KEY", "second-secret")
    assert :ok = Credentials.sync(enabled: true)

    assert {:ok,
            %{
              access_key_id: "second-access",
              secret_access_key: "second-secret",
              session_token: nil
            }} = Credentials.fetch()
  end

  @tag :unit
  test "reports missing stored and environment credentials" do
    expect(Ash, :get, 2, fn Credential, :object_store, _ -> {:ok, nil} end)
    assert {:error, :object_store_credentials_missing} = Credentials.sync(enabled: true)
    assert {:error, :object_store_credentials_missing} = Credentials.fetch()
  end

  @tag :unit
  test "uses vault credentials for the S3 adapter without inheriting an old session token" do
    Application.put_env(:jidoka, S3,
      enabled: true,
      client: JidokaTest.S3Client,
      client_config: [test_pid: self(), security_token: "stale"],
      credentials: :vault,
      bucket: "jidoka",
      region: "us-east-1",
      encryption: :aes256
    )

    credential = %Credential{
      name: :object_store,
      access_key_id: "vault-access",
      secret_access_key: "vault-secret"
    }

    expect(Ash, :get, 2, fn Credential, :object_store, _opts -> {:ok, credential} end)

    expect(Ash, :load, fn ^credential, _fields, _opts ->
      {:ok, %{credential | session_token: "vault-session"}}
    end)

    expect(Ash, :load, fn ^credential, _fields, _opts ->
      {:ok, %{credential | session_token: nil}}
    end)

    assert Jidoka.Storage.object_storage_enabled?()

    assert Jidoka.Storage.object_storage_configuration() ==
             %{enabled?: true, region: "us-east-1", encryption: :aes256}

    assert {:ok, [config: config, bucket: "jidoka", prefix: "/"]} = S3.adapter_options()
    assert config[:access_key_id] == "vault-access"
    assert config[:secret_access_key] == "vault-secret"
    assert config[:security_token] == "vault-session"

    assert {:ok, [config: config, bucket: "jidoka", prefix: "/"]} = S3.adapter_options()
    refute Keyword.has_key?(config, :security_token)
  end

  @tag :unit
  test "retains bootstrap values after a vault write failure and propagates read failures" do
    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", "bootstrap-access")
    System.put_env("JIDOKA_S3_SECRET_ACCESS_KEY", "bootstrap-secret")
    expect(Ash, :create, fn %Ash.Changeset{resource: Credential}, _ -> {:error, :unavailable} end)
    assert {:error, :unavailable} = Credentials.sync(enabled: true, environment: :standalone)
    assert System.get_env("JIDOKA_S3_ACCESS_KEY_ID") == "bootstrap-access"
    assert System.get_env("JIDOKA_S3_SECRET_ACCESS_KEY") == "bootstrap-secret"

    expect(Ash, :get, fn Credential, :object_store, _ -> {:error, :offline} end)
    assert {:error, :offline} = Credentials.fetch()
  end

  @tag :unit
  test "fetches decrypted fields and preserves errors at the credential boundary" do
    credential = %Credential{name: :object_store}
    expect(Ash, :get, 2, fn Credential, :object_store, _ -> {:ok, credential} end)

    values = %{access_key_id: "key", secret_access_key: "secret", session_token: nil}

    expect(Ash, :load, fn ^credential, [:access_key_id, :secret_access_key, :session_token], _ ->
      {:ok, struct!(credential, values)}
    end)

    assert {:ok, ^values} = Credentials.fetch()

    expect(Ash, :load, fn ^credential, _fields, _ -> {:error, :invalid_ciphertext} end)
    assert {:error, :invalid_ciphertext} = Credentials.fetch()
  end

  defp expect_stored_credentials(access, secret, token) do
    expect(Ash, :create, fn %Ash.Changeset{resource: Credential} = changeset, _options ->
      assert changeset.action.name == :put
      assert Ash.Changeset.get_argument(changeset, :access_key_id) == access
      assert Ash.Changeset.get_argument(changeset, :secret_access_key) == secret
      assert Ash.Changeset.get_argument(changeset, :session_token) == token
      {:ok, %Credential{name: :object_store}}
    end)
  end
end
