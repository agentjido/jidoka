defmodule Jidoka.Accounts.LocalSignInTest do
  use ExUnit.Case, async: false
  use Mimic

  import ExUnit.CaptureLog

  alias AshAuthentication.Strategy.MagicLink
  alias Jidoka.{Accounts, Mailer}
  alias Jidoka.Accounts.{MagicLinkSender, User}

  @moduletag :unit

  @email "owner@example.test"
  @owner %User{id: "owner-1", email: @email, node_owner: true}

  setup do
    values = [
      {Mailer, [adapter: Swoosh.Adapters.Local]},
      {:owner_email, @email},
      {:auth_origin, "http://jidoka.localhost:4000/"},
      {:auth_mail_from, "jidoka@example.test"}
    ]

    original =
      Map.new(values, fn {key, value} ->
        prior = Application.fetch_env(:jidoka, key)
        Application.put_env(:jidoka, key, value)
        {key, prior}
      end)

    on_exit(fn ->
      Enum.each(original, fn
        {key, {:ok, value}} -> Application.put_env(:jidoka, key, value)
        {key, :error} -> Application.delete_env(:jidoka, key)
      end)
    end)

    :ok
  end

  test "provides a local link only for the configured owner" do
    expect(Ash, :read_one, fn %{resource: User}, _opts -> {:ok, @owner} end)

    expect(MagicLink, :request_token_for, fn %{name: :magic_link}, @owner ->
      {:ok, "fixture+token"}
    end)

    assert Accounts.local_sign_in_email() == @email

    assert Accounts.local_sign_in_link(" OWNER@EXAMPLE.TEST ") ==
             {:ok, "http://jidoka.localhost:4000/auth/user/magic_link?token=fixture%2Btoken"}

    assert Accounts.local_sign_in_link("other@example.test") == :error
    assert Accounts.local_sign_in_link(nil) == :error

    for origin <- ["https://example.test", "http://localhost.example.test", "path-only"] do
      Application.put_env(:jidoka, :auth_origin, origin)
      assert Accounts.local_sign_in_email() == nil
      assert Accounts.local_sign_in_link(@email) == :error
    end
  end

  test "claims only the configured email and does not reprovision an existing owner" do
    expect(Ash, :read_one, 2, fn %{resource: User}, _opts -> {:ok, nil} end)
    expect(Ash, :read_one, fn %{resource: User}, _opts -> {:ok, @owner} end)

    expect(Ash, :create, fn changeset, _opts ->
      assert Ash.Changeset.get_attribute(changeset, :name) == "Owner"
      assert to_string(Ash.Changeset.get_attribute(changeset, :email)) == @email
      {:ok, @owner}
    end)

    assert Accounts.provision_owner_for_email("someone@example.test") == :ok
    assert Accounts.provision_owner_for_email(" OWNER@example.test ") == {:ok, @owner}
    assert Accounts.provision_owner_for_email(@email) == :ok
  end

  test "sends the sign-in message and excludes tokens and email addresses from a failure log" do
    expect(Mailer, :deliver, fn message ->
      assert message.from == {"Jidoka", "jidoka@example.test"}
      assert message.to == [{"", @email}]
      assert message.subject == "Sign in to Jidoka"
      assert message.text_body =~ "/auth/user/magic_link?token=fixture-token"
      {:ok, %{id: "fixture-message"}}
    end)

    expect(Mailer, :deliver, fn _message -> {:error, :delivery_failed} end)
    assert :ok = MagicLinkSender.send(@owner, "fixture-token", [])

    log = capture_log(fn -> assert :ok = MagicLinkSender.send(@owner, "private-token", []) end)
    assert log =~ "could not deliver"
    refute log =~ "private-token"
    refute log =~ @email
  end
end
