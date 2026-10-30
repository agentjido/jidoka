defmodule Jidoka.Storage.CredentialsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Storage.Credentials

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
    Enum.each(@names, &System.delete_env/1)

    on_exit(fn ->
      Enum.each(original, fn
        {name, nil} -> System.delete_env(name)
        {name, value} -> System.put_env(name, value)
      end)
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

    assert :ok = Credentials.sync(enabled: true)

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

    assert %{rows: [[encrypted_access, encrypted_secret, encrypted_session]]} =
             Ecto.Adapters.SQL.query!(
               Jidoka.Storage.Database.repo(),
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

  test "does not require credentials when object storage is local" do
    assert :ok = Credentials.sync(enabled: false)
  end
end
