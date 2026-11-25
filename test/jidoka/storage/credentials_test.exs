defmodule Jidoka.Storage.CredentialsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Storage.{Credentials, S3}

  @names [
    "JIDOKA_S3_ACCESS_KEY_ID",
    "JIDOKA_S3_SECRET_ACCESS_KEY",
    "JIDOKA_S3_SESSION_TOKEN",
    "AWS_ACCESS_KEY_ID",
    "AWS_SECRET_ACCESS_KEY",
    "AWS_SESSION_TOKEN"
  ]

  setup do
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
             Ecto.Adapters.SQL.query!(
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

  test "requires a complete bootstrap credential" do
    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", "partial")

    assert {:error, :object_store_credentials_incomplete} =
             Credentials.sync(enabled: true)
  end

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

  test "does not require credentials when object storage is local" do
    assert :ok = Credentials.sync(enabled: false)
  end

  test "imports AWS fallback credentials and clears only consumed values" do
    System.put_env("AWS_ACCESS_KEY_ID", "aws-access")
    System.put_env("AWS_SECRET_ACCESS_KEY", "aws-secret")

    assert :ok = Credentials.sync(enabled: true, environment: :standalone)

    assert {:ok,
            %{access_key_id: "aws-access", secret_access_key: "aws-secret", session_token: nil}} =
             Credentials.fetch()

    assert is_nil(System.get_env("AWS_ACCESS_KEY_ID"))
    assert is_nil(System.get_env("AWS_SECRET_ACCESS_KEY"))
  end

  test "shared runtime preserves both credential families" do
    System.put_env("AWS_ACCESS_KEY_ID", "host-access")
    System.put_env("AWS_SECRET_ACCESS_KEY", "host-secret")
    assert {:error, :object_store_credentials_missing} = Credentials.sync(enabled: true)

    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", "jidoka-access")
    System.put_env("JIDOKA_S3_SECRET_ACCESS_KEY", "jidoka-secret")
    assert :ok = Credentials.sync(enabled: true)
    assert {:ok, %{access_key_id: "jidoka-access"}} = Credentials.fetch()
    assert System.get_env("AWS_SECRET_ACCESS_KEY") == "host-secret"
    assert System.get_env("JIDOKA_S3_SECRET_ACCESS_KEY") == "jidoka-secret"
  end

  test "uses stored credentials when the environment is empty" do
    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", "stored-access")
    System.put_env("JIDOKA_S3_SECRET_ACCESS_KEY", "stored-secret")
    assert :ok = Credentials.sync(enabled: true)

    assert :ok = Credentials.sync(enabled: true)
    assert {:ok, %{access_key_id: "stored-access"}} = Credentials.fetch()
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

  test "reports missing stored and environment credentials" do
    assert {:error, :object_store_credentials_missing} = Credentials.sync(enabled: true)
    assert {:error, :object_store_credentials_missing} = Credentials.fetch()
  end

  test "supplies vault credentials to the S3 filesystem adapter" do
    System.put_env("JIDOKA_S3_ACCESS_KEY_ID", "vault-access")
    System.put_env("JIDOKA_S3_SECRET_ACCESS_KEY", "vault-secret")
    System.put_env("JIDOKA_S3_SESSION_TOKEN", "vault-session")
    assert :ok = Credentials.sync(enabled: true)

    Application.put_env(:jidoka, S3,
      enabled: true,
      client: JidokaTest.S3Client,
      client_config: [test_pid: self()],
      credentials: :vault,
      bucket: "jidoka",
      region: "us-east-1",
      encryption: :aes256
    )

    assert {:ok, [config: config, bucket: "jidoka", prefix: "/"]} = S3.adapter_options()
    assert config[:access_key_id] == "vault-access"
    assert config[:secret_access_key] == "vault-secret"
    assert config[:security_token] == "vault-session"
  end
end
