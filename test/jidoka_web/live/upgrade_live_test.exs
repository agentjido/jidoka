defmodule JidokaWeb.UpgradeLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Jidoka.System.UpgradeCheck

  @setting "updates.automatic_checks"

  setup do
    original =
      for key <- [:inference_scanner, :inference_local_models],
          do: {key, Application.fetch_env(:jidoka, key)}

    Application.put_env(:jidoka, :inference_scanner, Jidoka.InferenceScannerStub)
    Application.put_env(:jidoka, :inference_local_models, [])

    on_exit(fn ->
      Enum.each(original, fn
        {key, {:ok, value}} -> Application.put_env(:jidoka, key, value)
        {key, :error} -> Application.delete_env(:jidoka, key)
      end)
    end)

    :ok
  end

  test "shows a release on open Chat, then hides it when automatic checks are off", %{conn: conn} do
    :ok = Jidoka.Settings.put(@setting, false)
    fixture_checker()

    {:ok, chat, _html} = live(conn, ~p"/chat")
    {:ok, settings, _html} = live(conn, ~p"/settings")
    assert has_element?(settings, "#updates", "Installed version 1.2.0")
    assert has_element?(settings, "#upgrade-check-result", "Automatic checks are off.")
    refute has_element?(chat, "#chat-upgrade-notice")

    settings
    |> form("#upgrade-settings-form", upgrades: %{automatic: true})
    |> render_change()

    release_response()

    assert has_element?(
             chat,
             "#chat-upgrade-notice a[href='https://github.com/jidoka-fixture/desktop/releases/tag/v1.3.0']",
             "View release"
           )

    assert has_element?(settings, "#upgrade-check-result", "Jidoka 1.3.0 is available.")
    assert has_element?(settings, "#updates time")
    assert {:ok, true} = Jidoka.Settings.get(@setting)

    settings
    |> form("#upgrade-settings-form", upgrades: %{automatic: false})
    |> render_change()

    assert has_element?(settings, "#upgrade-check-result", "Automatic checks are off.")
    refute has_element?(chat, "#chat-upgrade-notice")
    assert {:ok, false} = Jidoka.Settings.get(@setting)
  end

  test "manual check shows a result in Settings while automatic checks are off", %{conn: conn} do
    :ok = Jidoka.Settings.put(@setting, false)
    fixture_checker()
    {:ok, chat, _html} = live(conn, ~p"/chat")
    {:ok, settings, _html} = live(conn, ~p"/settings")

    settings |> element("#check-for-upgrade") |> render_click()
    assert has_element?(settings, "#upgrade-check-result", "Checking for updates…")
    release_response()

    assert has_element?(settings, "#upgrade-release-link", "View release")
    refute has_element?(chat, "#chat-upgrade-notice")
    assert {:ok, false} = Jidoka.Settings.get(@setting)
  end

  @tag authenticated: false
  test "sign-in does not expose the update controls", %{conn: conn} do
    {:ok, _user} = register_incomplete_user()
    :ok = complete_global_onboarding()
    fixture_checker()
    release_response()

    assert {:error, {:redirect, %{to: "/sign-in"}}} = live(conn, ~p"/settings")
  end

  defp fixture_checker do
    owner = self()
    Req.Test.set_req_test_to_shared()

    Req.Test.stub(__MODULE__, fn conn ->
      send(owner, {:release_fixture, self()})

      receive do
        :respond ->
          Req.Test.json(conn, %{
            "tag_name" => "v1.3.0",
            "published_at" => "2026-11-23T12:00:00Z",
            "draft" => false,
            "prerelease" => false,
            "assets" => [%{"name" => "Jidoka-1.3.0-macos-arm64.dmg", "state" => "uploaded"}]
          })
      end
    end)

    assert :ok = Jidoka.subscribe_to_upgrades()
    task_supervisor = start_supervised!(Task.Supervisor)

    start_supervised!(
      {UpgradeCheck,
       repository: "jidoka-fixture/desktop",
       version: "1.2.0",
       architecture: "arm64",
       clock: fn -> DateTime.to_unix(~U[2026-11-25 12:00:00Z]) end,
       task_supervisor: task_supervisor,
       request_options: [plug: {Req.Test, __MODULE__}]}
    )
  end

  defp release_response do
    assert_receive {:release_fixture, task}
    _state = :sys.get_state(UpgradeCheck)
    flush_status()
    send(task, :respond)
    assert_receive :upgrade_status_changed
    assert %{status: :available} = Jidoka.upgrade_status()
  end

  defp flush_status do
    receive do
      :upgrade_status_changed -> flush_status()
    after
      0 -> :ok
    end
  end
end
