defmodule Jidoka.System.UpgradeCheckTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jidoka.System.UpgradeCheck

  @moduletag :unit
  @time ~U[2026-11-25 12:00:00Z]
  @day 86_400
  @setting "updates.automatic_checks"

  setup do
    Mimic.set_mimic_global()

    preference =
      start_supervised!(%{Agent.child_spec(fn -> :unset end) | id: :upgrade_preference})

    stub(Jidoka.Settings, :get, fn @setting ->
      case Agent.get(preference, & &1) do
        :unset -> {:error, :setting_not_found}
        value -> {:ok, value}
      end
    end)

    stub(Jidoka.Settings, :put, fn @setting, value ->
      Agent.update(preference, fn _prior -> value end)
    end)

    unless Process.whereis(Jidoka.PubSub) do
      {:ok, _} = Application.ensure_all_started(:phoenix_pubsub)
      start_supervised!({Phoenix.PubSub, name: Jidoka.PubSub})
    end

    owner = self()
    clock = start_supervised!({Agent, fn -> DateTime.to_unix(@time) end})
    supervisor = start_supervised!(Task.Supervisor)
    Req.Test.set_req_test_to_shared()

    Req.Test.stub(__MODULE__, fn conn ->
      send(owner, {:upgrade_request, self(), conn})

      receive do
        {:upgrade_response, response} -> response.(conn)
      end
    end)

    assert :ok = Jidoka.subscribe_to_upgrades()

    options = [
      repository: "jidoka-fixture/releases",
      version: "1.2.0",
      architecture: "arm64",
      clock: fn -> Agent.get(clock, & &1) end,
      task_supervisor: supervisor,
      request_options: [plug: {Req.Test, __MODULE__}]
    ]

    %{options: options, clock: clock, preference: preference}
  end

  test "does not start a production checker in test" do
    assert %{configured?: false, installed: installed, status: :unavailable} =
             JidokaLink.system(:upgrade_status)

    assert {:ok, %Version{}} = Version.parse(installed)
    assert {:error, :unavailable} = Jidoka.check_for_upgrade()
    refute_received {:upgrade_request, _, _}
  end

  test "announces only a stable, applicable release and recomputes eligibility on 304", context do
    checker = start_supervised!({UpgradeCheck, context.options})
    {task, conn} = request(checker)

    assert conn.host == "api.github.com"
    assert conn.request_path == "/repos/jidoka-fixture/releases/releases/latest"
    assert Plug.Conn.get_req_header(conn, "authorization") == []
    assert %{status: :checking, notification: nil} = Jidoka.upgrade_status()

    assert %{status: :pending, update: nil} =
             respond(task, fn conn ->
               conn
               |> Plug.Conn.put_resp_header("etag", ~s("release-v1.3.0"))
               |> Req.Test.json(release(@day - 1))
             end)

    Agent.update(context.clock, &(&1 + 1))
    assert :ok = Jidoka.check_for_upgrade()
    {task, conn} = request(checker)
    assert Plug.Conn.get_req_header(conn, "if-none-match") == [~s("release-v1.3.0")]

    assert %{status: :available, update: candidate, notification: candidate} =
             respond(task, &Plug.Conn.send_resp(&1, 304, ""))

    assert candidate == %{
             version: "1.3.0",
             url: "https://github.com/jidoka-fixture/releases/releases/tag/v1.3.0"
           }

    assert {:error, :cooldown} = Jidoka.check_for_upgrade()
    assert %{notification: ^candidate} = JidokaLink.system(:upgrade_status)
  end

  test "turning off checks cancels an automatic request and reloads the saved preference", %{
    options: options,
    preference: preference
  } do
    checker = start_supervised!({UpgradeCheck, options})
    {task, _conn} = request(checker)
    ref = monitor_request(task)

    assert :ok = Jidoka.set_automatic_upgrade_checks(false)
    assert_receive {:DOWN, ^ref, :process, ^task, :killed}
    assert %{status: :disabled, automatic?: false, notification: nil} = Jidoka.upgrade_status()
    assert Agent.get(preference, & &1) == false

    stop_supervised!(UpgradeCheck)
    checker = start_supervised!({UpgradeCheck, options})
    assert %{status: :disabled, automatic?: false} = Jidoka.upgrade_status()
    refute_received {:upgrade_request, _, _}

    assert :ok = Jidoka.check_for_upgrade()
    {task, _conn} = request(checker)
    assert :ok = Jidoka.check_for_upgrade()
    refute_received {:upgrade_request, _, _}

    assert %{status: :available, notification: nil, update: %{version: "1.3.0"}} =
             respond(task, &Req.Test.json(&1, release(@day)))
  end

  test "keeps a notice during a temporary failure and clears it when its cache expires",
       context do
    checker = start_supervised!({UpgradeCheck, context.options})
    {task, _conn} = request(checker)

    assert %{notification: %{version: "1.3.0"}} =
             respond(task, &Req.Test.json(&1, release(@day)))

    assert :ok = Jidoka.check_for_upgrade()
    {task, _conn} = request(checker)

    assert %{status: :unavailable, notification: %{version: "1.3.0"}} =
             respond(task, &Req.Test.transport_error(&1, :timeout))

    {_timer, token} = :sys.get_state(checker).expiry
    send(checker, {:expire, token})
    assert_receive :upgrade_status_changed
    assert %{status: :unavailable, notification: nil} = Jidoka.upgrade_status()
  end

  test "clears a removed release and honors a rate limit", context do
    checker = start_supervised!({UpgradeCheck, context.options})
    {task, _conn} = request(checker)
    assert %{status: :available} = respond(task, &Req.Test.json(&1, release(@day)))

    assert :ok = Jidoka.check_for_upgrade()
    {task, _conn} = request(checker)

    assert %{status: :unavailable, notification: nil} =
             respond(task, &Plug.Conn.send_resp(&1, 404, ""))

    Agent.update(context.clock, &(&1 + 60))
    assert :ok = Jidoka.check_for_upgrade()
    {task, _conn} = request(checker)

    assert %{status: :unavailable} =
             respond(task, fn conn ->
               conn
               |> Plug.Conn.put_resp_header("retry-after", "7200")
               |> Plug.Conn.send_resp(429, "")
             end)

    Agent.update(context.clock, &(&1 + 3_601))
    assert {:error, :rate_limited} = Jidoka.check_for_upgrade()
    refute_received {:upgrade_request, _, _}
  end

  test "skips automatic checks on a settings failure and keeps the prior choice on write error",
       context do
    Mimic.stub(Jidoka.Settings, :get, fn @setting -> {:error, :settings_storage_error} end)

    Mimic.stub(Jidoka.Settings, :put, fn @setting, true ->
      {:error, :settings_storage_error}
    end)

    start_supervised!({UpgradeCheck, context.options})

    assert %{status: :unavailable, automatic?: false} = Jidoka.upgrade_status()
    assert {:error, :settings_unavailable} = Jidoka.set_automatic_upgrade_checks(true)
    assert %{automatic?: false} = Jidoka.upgrade_status()
    refute_received {:upgrade_request, _, _}
  end

  test "preserves a manual request when automatic updates are disabled and handles its deadline",
       context do
    Agent.update(context.preference, fn _ -> false end)
    checker = start_supervised!({UpgradeCheck, context.options})
    assert %{automatic?: false, status: :disabled} = Jidoka.upgrade_status()

    assert :ok = Jidoka.set_automatic_upgrade_checks(true)
    {first, _conn} = request(checker)

    assert %{status: :unavailable} =
             respond(first, &Req.Test.json(&1, %{"tag_name" => nil}))

    assert :ok = Jidoka.check_for_upgrade()
    {task, _conn} = request(checker)
    assert :ok = Jidoka.set_automatic_upgrade_checks(false)
    flush_status()
    ref = :sys.get_state(checker).request.task.ref
    monitor = monitor_request(task)

    send(checker, {:request_timeout, ref})

    assert_receive {:DOWN, ^monitor, :process, ^task, :killed}
    assert_receive :upgrade_status_changed
    assert %{automatic?: false, status: :unavailable} = Jidoka.upgrade_status()
    assert {:error, :cooldown} = Jidoka.check_for_upgrade()
  end

  test "recovers from an update task crash and a 304 without a cached release", context do
    checker = start_supervised!({UpgradeCheck, context.options})
    {first, _conn} = request(checker)
    Process.exit(first, :kill)
    assert_receive :upgrade_status_changed
    assert %{status: :unavailable, update: nil} = Jidoka.upgrade_status()

    assert :ok = Jidoka.check_for_upgrade()
    {task, _conn} = request(checker)

    assert %{status: :unavailable, update: nil} =
             respond(task, &Plug.Conn.send_resp(&1, 304, ""))
  end

  defp monitor_request(task) do
    ref = Process.monitor(task)
    # The checker sends the exit signal. Confirm the task has processed our monitor first.
    assert {:monitored_by, monitors} = Process.info(task, :monitored_by)
    assert self() in monitors
    ref
  end

  defp request(checker) do
    assert_receive {:upgrade_request, task, conn}
    _state = :sys.get_state(checker)
    flush_status()
    {task, conn}
  end

  defp respond(task, response) do
    send(task, {:upgrade_response, response})
    assert_receive :upgrade_status_changed
    Jidoka.upgrade_status()
  end

  defp flush_status do
    receive do
      :upgrade_status_changed -> flush_status()
    after
      0 -> :ok
    end
  end

  defp release(age) do
    %{
      "tag_name" => "v1.3.0",
      "published_at" => @time |> DateTime.add(-age) |> DateTime.to_iso8601(),
      "draft" => false,
      "prerelease" => false,
      "html_url" => "https://example.test/untrusted",
      "assets" => [%{"name" => "Jidoka-1.3.0-macos-arm64.dmg", "state" => "uploaded"}]
    }
  end
end
