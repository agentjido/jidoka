defmodule Jidoka.HostLinkRunLuaTest do
  use ExUnit.Case, async: false
  @moduletag :unit

  alias Jido.{Joi, Signal}
  alias Jidoka.Agents.Actions.RunLua
  alias JidokaLink.Operation

  @behaviour Operation

  @operation "fixture.cases.get"
  @entry Operation.published(__ENV__, :get,
           id: @operation,
           kind: "query",
           version: 1,
           description: "Read one fixture case.",
           target: :principal,
           schema:
             Joi.object(
               %{"id" => Joi.string() |> Joi.min(1) |> Joi.required()},
               unrecognized_keys: :error
             )
         )

  @impl Operation
  def operations, do: [published: Application.fetch_env!(:jidoka, :host_link_test_entries)]

  @impl Operation
  def run(:get, %{"id" => id}, %{principal: {:agent, agent}} = context),
    do: {:ok, %{"id" => id, "agent" => agent, "trace" => Map.get(context, :link_turn)}}

  def call("catalog.search", _args, _caller), do: {:ok, %{"items" => ["legacy"]}}

  setup do
    configure(:host_link_test_entries, [@entry])
    configure(:link_operation_modules, [{__MODULE__, transports: [:lua]}])
    configure(:lua_link_grants, %{"reader" => [@operation]})
    :ok
  end

  test "RunLua discovers and calls an operation with grants from the runtime Agent ID" do
    start_supervised!(JidokaLink)

    assert %{"items" => [%{"id" => @operation, "required" => ["id"], "arguments" => args}]} =
             lua_search("catalog.search", "reader") |> JSON.decode!()

    assert args == %{"id" => "string"}

    script =
      ~S[local result, err = call("fixture.cases.get", '{"id":"case-1"}'); return result or err]

    trace = %{turn_id: "turn-1", jido_tool_call_id: "call-1"}

    assert {:ok, %{"text" => text, "lua_calls" => [%{"name" => @operation, "status" => "ok"}]}} =
             RunLua.run(%{script: script}, Map.put(trace, :agent_id, "reader"))

    assert JSON.decode!(text) == %{
             "id" => "case-1",
             "agent" => "reader",
             "trace" => %{"turn_id" => "turn-1", "jido_tool_call_id" => "call-1"}
           }

    assert JSON.decode!(lua_search("catalog.search", "other")) == %{"items" => []}

    assert {:ok, %{"text" => "operation_denied_or_invalid_arguments", "lua_calls" => []}} =
             RunLua.run(%{script: script}, %{
               agent_id: "other",
               principal: {:agent, "reader"},
               grants: MapSet.new([{@operation, "reader"}])
             })
  end

  test "an external Link context cannot discover or call a Lua-only operation" do
    start_supervised!(JidokaLink)

    context = %{
      principal: {:agent, "reader"},
      grants: MapSet.new([{@operation, "reader"}]),
      link_transport: :lua
    }

    assert {:ok, %{"items" => []}} = JidokaLink.catalog(context, {:search, @operation})
    refute @operation in JidokaLink.inspect_grant_operations()

    assert {:ok, %{data: %{"status" => "error", "error" => %{"code" => "unknown_operation"}}}} =
             JidokaLink.handle(context, request(%{"id" => "case-1"}))
  end

  test "explicit Link exposure still requires the principal grant" do
    Application.put_env(:jidoka, :link_operation_modules, [
      {__MODULE__, transports: [:lua, :link]}
    ])

    start_supervised!(JidokaLink)

    context = %{principal: {:agent, "reader"}, grants: MapSet.new([{@operation, "reader"}])}

    assert {:ok, %{"items" => [%{"id" => @operation}]}} =
             JidokaLink.catalog(context, {:search, @operation})

    assert {:ok, %{data: %{"status" => "ok", "result" => %{"id" => "case-1"}}}} =
             JidokaLink.handle(context, request(%{"id" => "case-1"}))

    context = %{context | principal: {:agent, "other"}}
    assert {:ok, %{"items" => []}} = JidokaLink.catalog(context, {:search, @operation})

    assert {:ok, %{data: %{"status" => "error", "error" => %{"code" => "forbidden"}}}} =
             JidokaLink.handle(context, request(%{"id" => "case-1"}))
  end

  test "RunLua checks the registered input schema" do
    start_supervised!(JidokaLink)

    for json <- ["{}", ~s({"id":7}), ~s({"id":"case-1","agent_id":"other"})] do
      script = "local result, err = call(\"#{@operation}\", [=[#{json}]=]); return result or err"

      assert {:ok,
              %{
                "text" => "invalid_input",
                "lua_calls" => [%{"name" => @operation, "status" => "error"}]
              }} = RunLua.run(%{script: script}, %{agent_id: "reader"})
    end
  end

  test "the explicit Link search name works with a legacy local search callback" do
    configure(:lua_operations, %{"catalog.search" => __MODULE__})
    configure(:lua_grants, %{"reader" => ["catalog.search"]})
    start_supervised!(JidokaLink)

    assert JSON.decode!(lua_search("catalog.search", "reader")) == %{"items" => ["legacy"]}
    assert lua_search("catalog.search", "other") == "operation_denied_or_invalid_arguments"

    assert %{"items" => [%{"id" => @operation}]} =
             lua_search("link.catalog.search", "reader") |> JSON.decode!()
  end

  test "a built-in catalog needs no host process and retains the same grants after a host stops" do
    Application.put_env(:jidoka, :link_operation_modules, [])
    Application.put_env(:jidoka, :lua_link_grants, %{})
    assert :ignore = JidokaLink.Catalog.start_link([])
    grants = JidokaLink.inspect_grant_operations()
    assert "chat.post" in grants
    refute @operation in grants

    Application.put_env(:jidoka, :link_operation_modules, [{__MODULE__, transports: [:link]}])
    start_supervised!(JidokaLink)
    assert @operation in JidokaLink.inspect_grant_operations()
    stop_supervised!(JidokaLink.child_spec([]).id)
    assert JidokaLink.inspect_grant_operations() == grants
  end

  test "Link uses the startup snapshot until the catalog stops" do
    start_supervised!(JidokaLink)
    Application.put_env(:jidoka, :link_operation_modules, [])
    Application.put_env(:jidoka, :lua_link_grants, %{})
    Application.put_env(:jidoka, :host_link_test_entries, [])

    assert %{"items" => [%{"id" => @operation}]} =
             lua_search("link.catalog.search", "reader") |> JSON.decode!()

    stop_supervised!(JidokaLink.child_spec([]).id)
    assert JSON.decode!(lua_search("link.catalog.search", "reader")) == %{"items" => []}
  end

  test "startup rejects duplicate operation IDs" do
    Application.put_env(:jidoka, :host_link_test_entries, [@entry, @entry])
    assert {:error, {{:invalid_link_registration, reason}, _child}} = start_supervised(JidokaLink)
    assert reason =~ "Duplicate published Link operation ID \"#{@operation}\""
  end

  test "startup rejects registration of an unavailable module" do
    Application.put_env(:jidoka, :link_operation_modules, [{Enum, transports: [:lua]}])
    assert {:error, {{:invalid_link_registration, reason}, _child}} = start_supervised(JidokaLink)
    assert reason =~ "Enum must export operations/0 and run/3"
  end

  test "startup rejects a Lua grant for a Link-only operation" do
    Application.put_env(:jidoka, :link_operation_modules, [{__MODULE__, transports: [:link]}])
    assert {:error, {{:invalid_link_registration, reason}, _child}} = start_supervised(JidokaLink)
    assert reason =~ "Unknown Lua Link operation \"#{@operation}\""
  end

  defp configure(key, value) do
    previous = Application.fetch_env(:jidoka, key)
    Application.put_env(:jidoka, key, value)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:jidoka, key, value)
        :error -> Application.delete_env(:jidoka, key)
      end
    end)
  end

  defp lua_search(name, agent) do
    script =
      """
      local result, err = call("#{name}", '{"text":"#{@operation}"}')
      return result or err
      """

    assert {:ok, %{"text" => text}} = RunLua.run(%{script: script}, %{agent_id: agent})
    text
  end

  defp request(data) do
    Signal.new!(@entry.signal.type(), data,
      source: "/jidoka/link/lua",
      dataschema: @entry.signal.dataschema()
    )
  end

  test "registration rejects invalid target, grant, and transport settings" do
    alias JidokaLink.Catalog.HostOperations
    modules = [{__MODULE__, transports: [:lua]}]

    assert_raise ArgumentError, ~r/already in use/, fn ->
      HostOperations.load!(modules, MapSet.new([@operation]))
    end

    assert_raise ArgumentError, ~r/Duplicate host/, fn ->
      HostOperations.load!(modules ++ modules, MapSet.new())
    end

    assert_raise ArgumentError, ~r/Invalid transports/, fn ->
      HostOperations.load!([{__MODULE__, transports: []}], MapSet.new())
    end

    assert_raise ArgumentError, ~r/Agent IDs/, fn ->
      HostOperations.lua_grants!(%{"reader" => :all}, [])
    end

    for entry <- [%{@entry | target: :room}, %{@entry | grant: "other"}] do
      Application.put_env(:jidoka, :host_link_test_entries, [entry])

      assert_raise ArgumentError, ~r/Invalid host Link operation/, fn ->
        HostOperations.load!(modules, MapSet.new())
      end
    end
  end
end
