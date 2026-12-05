defmodule JidokaWeb.OwnerAuthTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias AshAuthentication.{Info, Strategy}
  alias Jidoka.Accounts.User

  @moduletag authenticated: false
  @owner_email "owner@jidoka.test"
  @origin "http://localhost:4002"

  test "configured owner can confirm one sign-in email", %{conn: conn} do
    put_config(:owner_email, @owner_email)
    put_config(:auth_origin, @origin)
    put_config(:auth_mail_delivery, true)

    path = "/auth/user/magic_link/request"
    unknown = post(conn, path, %{"user" => %{"email" => "unknown@jidoka.test"}})
    assert redirected_to(unknown) == "/"
    assert {:ok, nil} = Jidoka.Accounts.owner()
    refute_received {:email, _email}

    requested = post(recycle(unknown), path, %{"user" => %{"email" => @owner_email}})
    assert redirected_to(requested) == "/"
    refute Phoenix.Flash.get(requested.assigns.flash, :sign_in_link)
    assert_received {:email, %{to: [{_, @owner_email}], text_body: body}}
    [url] = Regex.run(~r{http://\S+}, body)
    %URI{path: confirmation_path, query: query} = URI.parse(url)
    assert String.starts_with?(url, @origin <> "/auth/user/magic_link?")
    %{"token" => token} = URI.decode_query(query)

    confirmation = get(recycle(requested), confirmation_path <> "?" <> query)
    document = confirmation |> html_response(200) |> LazyHTML.from_document()
    form = LazyHTML.query_by_id(document, "magic-link-confirm")
    assert LazyHTML.attribute(form, "action") == [confirmation_path]

    assert LazyHTML.attribute(LazyHTML.query(form, "input[name='user[token]']"), "value") == [
             token
           ]

    assert {:ok, %User{id: owner_id}} = Jidoka.Accounts.owner()
    refute get_session(confirmation, "jidoka_user_token")

    accepted = post(recycle(confirmation), confirmation_path, %{"user" => %{"token" => token}})
    assert redirected_to(accepted) == "/"
    assert %User{id: ^owner_id} = accepted.assigns.jidoka_user

    replay = post(build_conn(), confirmation_path, %{"token" => token})
    assert redirected_to(replay) == "/sign-in"
    refute get_session(replay, "jidoka_user_token")
  end

  test "a loopback install without mail delivery shows the owner sign-in link", %{conn: conn} do
    put_config(:owner_email, @owner_email)
    put_config(:auth_origin, @origin)
    put_config(:auth_mail_delivery, true)
    put_config(Jidoka.Mailer, adapter: Swoosh.Adapters.Local)
    conn = %{conn | host: "localhost"}

    path = "/auth/user/magic_link/request"
    unknown = post(conn, path, %{"user" => %{"email" => "unknown@jidoka.test"}})
    refute Phoenix.Flash.get(unknown.assigns.flash, :sign_in_link)

    requested = post(recycle(unknown), path, %{"user" => %{"email" => @owner_email}})
    assert redirected_to(requested) == "/"
    url = Phoenix.Flash.get(requested.assigns.flash, :sign_in_link)
    assert String.starts_with?(url, @origin <> "/auth/user/magic_link?")

    {:ok, view, _html} = requested |> recycle() |> live(~p"/")
    assert has_element?(view, "#local-sign-in-link[href='#{url}']")

    %URI{path: confirmation_path, query: query} = URI.parse(url)
    accepted = post(build_conn(), confirmation_path, URI.decode_query(query))
    assert redirected_to(accepted) == "/"
    assert %User{node_owner: true} = accepted.assigns.jidoka_user

    put_config(:auth_origin, "https://jidoka.example")
    assert Jidoka.Accounts.local_sign_in_email() == nil
    assert Jidoka.Accounts.local_sign_in_link(@owner_email) == :error
  end

  test "the local mailer keeps the link private from nonlocal requests", %{conn: conn} do
    put_config(:owner_email, @owner_email)
    put_config(:auth_origin, @origin)
    put_config(:auth_mail_delivery, true)
    put_config(Jidoka.Mailer, adapter: Swoosh.Adapters.Local)

    for request <- [
          %{conn | host: "localhost", remote_ip: {192, 0, 2, 1}},
          %{conn | host: "jidoka.example"}
        ] do
      requested =
        post(request, "/auth/user/magic_link/request", %{"user" => %{"email" => @owner_email}})

      assert redirected_to(requested) == "/"
      refute Phoenix.Flash.get(requested.assigns.flash, :sign_in_link)
    end
  end

  test "GitHub and Google sign in only with the linked provider subject" do
    {:ok, owner} = Jidoka.Accounts.claim_local_owner("Owner", @owner_email)
    owner_id = owner.id

    for name <- [:github, :google] do
      strategy = Info.strategy!(User, name)

      params = %{
        user_info: %{"sub" => "stable-subject", "email" => @owner_email, "email_verified" => true},
        oauth_tokens: %{"access_token" => "provider-access-token"}
      }

      assert {:error, _reason} = Strategy.action(strategy, :sign_in, params, [])

      assert {:ok, %User{id: ^owner_id}} =
               Strategy.action(strategy, :sign_in, params,
                 context: %{jidoka_provider_link_owner: owner_id}
               )

      changed_email = put_in(params.user_info["email"], "other@jidoka.test")
      assert {:ok, %User{id: ^owner_id}} = Strategy.action(strategy, :sign_in, changed_email, [])

      other_subject = put_in(params.user_info["sub"], "different-subject")
      assert {:error, _reason} = Strategy.action(strategy, :sign_in, other_subject, [])
    end
  end

  test "GitHub uses the configured callback and PKCE", %{conn: conn} do
    put_config(:auth_providers, %{
      github: %{
        client_id: "fixture",
        client_secret: "fixture-secret",
        redirect_uri: @origin <> "/auth"
      }
    })

    conn = get(conn, "/auth/user/github")
    uri = URI.parse(redirected_to(conn))
    params = URI.decode_query(uri.query)
    assert uri.host == "github.com"
    assert params["redirect_uri"] == @origin <> "/auth/user/github/callback"
    assert params["code_challenge_method"] == "S256"
    assert is_binary(params["state"])
  end

  defp put_config(key, value) do
    previous = Application.fetch_env(:jidoka, key)
    Application.put_env(:jidoka, key, value)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:jidoka, key, value)
        :error -> Application.delete_env(:jidoka, key)
      end
    end)
  end
end
