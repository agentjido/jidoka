defmodule JidokaLinkTest.ACPBridgeTest do
  use ExUnit.Case, async: false

  import Mimic, only: [verify_on_exit!: 1]

  alias Arbor.ACP.Agent
  alias JidokaLink.ACP

  @moduletag :unit
  @agent "desk"
  @url "ws://localhost/socket"
  @token String.duplicate("a", 32)
  @variables ~w(JIDOKA_ACP_AGENT_ID JIDOKA_LINK_URL JIDOKA_LINK_TOKEN)

  setup :verify_on_exit!

  setup do
    Mimic.copy(Agent)
    Mimic.copy(WebSockex)

    :ok
  end

  test "checks run configuration before starting the ACP handler" do
    preserve_run_env()
    Mimic.reject(Agent, :run, 1)
    System.delete_env("JIDOKA_ACP_AGENT_ID")
    assert {:error, :missing_agent_id} = ACP.run()

    System.put_env("JIDOKA_ACP_AGENT_ID", String.duplicate("a", 65))
    assert {:error, :invalid_agent_id} = ACP.run()

    System.put_env("JIDOKA_ACP_AGENT_ID", @agent)
    System.delete_env("JIDOKA_LINK_URL")
    assert {:error, :missing_link_url_or_token} = ACP.run()
  end

  test "uses stderr for logs and closes the bridge when the stdio Agent fails" do
    preserve_run_env()
    :logger.remove_handler(:default)
    :ok = :logger.add_handler(:default, :logger_std_h, %{config: %{type: :standard_io}})

    System.put_env(%{
      "JIDOKA_ACP_AGENT_ID" => @agent,
      "JIDOKA_LINK_URL" => @url,
      "JIDOKA_LINK_TOKEN" => @token
    })

    socket = self()
    Mimic.expect(WebSockex, :start_link, fn @url, _module, _state, _opts -> {:ok, socket} end)

    Mimic.expect(Agent, :run, fn opts ->
      assert {:ok, %{config: %{type: :standard_error}}} = :logger.get_handler_config(:default)

      assert [agent_id: @agent, request: request, events: events, tasks: tasks] =
               opts[:handler_opts]

      assert is_function(request, 1)
      assert is_function(events, 2)
      send(self(), {:supervisor, tasks, Process.monitor(tasks)})
      raise "stdio closed"
    end)

    Mimic.expect(WebSockex, :cast, fn ^socket, :close -> :ok end)
    assert_raise RuntimeError, "stdio closed", fn -> ACP.run() end
    assert_received {:supervisor, supervisor, ref}
    assert_receive {:DOWN, ^ref, :process, ^supervisor, :normal}
  end

  test "supervised ACP preserves the injected transport and callbacks" do
    request = fn _signal -> :ok end
    events = fn _, _ -> :ok end
    tasks = start_supervised!(Task.Supervisor)
    transport = {:memory, self()}

    config = [
      agent_id: @agent,
      request: request,
      events: events,
      tasks: tasks,
      transport: transport
    ]

    assert %{id: ACP, start: {ACP, :start_link, [^config]}} = ACP.child_spec(config)
    observer = self()

    Mimic.expect(Agent, :start_link, fn opts ->
      assert opts[:transport] == transport

      assert [agent_id: @agent, request: ^request, events: ^events, tasks: ^tasks] =
               opts[:handler_opts]

      assert opts[:pending_request_timeout] > opts[:handler_request_timeout]
      {:ok, observer}
    end)

    assert {:ok, ^observer} = ACP.start_link(config)
  end

  defp preserve_run_env do
    previous = Map.new(@variables, &{&1, System.get_env(&1)})
    logger = :logger.get_handler_config(:default)

    on_exit(fn ->
      for {key, value} <- previous do
        if value, do: System.put_env(key, value), else: System.delete_env(key)
      end

      :logger.remove_handler(:default)

      case logger do
        {:ok, %{module: module} = config} ->
          :ok = :logger.add_handler(:default, module, Map.drop(config, [:id, :module]))

        {:error, _reason} ->
          :ok
      end
    end)
  end
end
