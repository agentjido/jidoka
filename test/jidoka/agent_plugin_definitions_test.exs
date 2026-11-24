defmodule Jidoka.AgentPluginDefinitionsTest do
  use Jidoka.StorageCase, async: false

  @realm %{"id" => "jido.realm", "vsn" => 1}
  @chat %{"id" => "jido.chat", "vsn" => 1}
  @memory %{"id" => "jido.memory", "vsn" => 1}
  @connect %{"id" => "connect/fixture/fixture.item.get", "vsn" => 1}
  @timer %{"id" => "Elixir.Jido.Plugin.Timer", "vsn" => 1}
  @browser %{"id" => "Elixir.Jido.Browser.Plugin", "vsn" => 3}

  test "revises a named Realm and restores the previous plugin declaration" do
    realm = plugin(@realm, fields(%{"realms" => [realm("fixture/realm-name")]}))
    original = save("workspace", [realm])

    new_realm =
      plugin(@realm, fields(%{"realms" => [realm("fixture/realm-name"), realm(key_id("files"))]}))

    assert {:ok, edit} =
             Jidoka.preview_agent_definition({:edit, original.id, %{"plugins" => [new_realm]}})

    assert edit.base_stream_version == 1
    assert edit.effective_capabilities |> Enum.map(& &1["key"]) == [@realm]

    assert {:ok, revised} =
             Jidoka.revise_agent(original.id, edit.document, expected_stream_version: 1)

    assert plugin_data(revised.document, @realm) == new_realm["config"]
    assert {:ok, restored} = Jidoka.restore_agent(original.id, 1, expected_stream_version: 2)
    assert restored.restored_from_definition_version == 1
    assert restored.document == original.document

    assert {:ok, [^original, ^revised, ^restored]} =
             Jidoka.agent_definition_history(original.id)

    assert {:ok, validated} = Jidoka.preview_agent_definition({:document, restored.document})
    assert validated.document == original.document
  end

  test "stores a Memory source backed by a Connect Action alongside Chat and Realm" do
    memory =
      plugin(
        @memory,
        fields(%{
          "collections" => fields(%{}),
          "bindings" =>
            fields(%{
              "source" =>
                fields(%{
                  "request" => fields(%{"lookup" => tagged_atom(@connect["id"])})
                })
            })
        })
      )

    realm = plugin(@realm, fields(%{"realms" => [realm("fixture/realm-name")]}))
    stored = save("connected-workspace", [memory, chat_plugin(["room-1", "room-2"]), realm])

    assert {:ok, checked} = Jidoka.preview_agent_definition({:document, stored.document})
    assert checked.document == stored.document
    assert plugin_data(checked.document, @memory) == memory["config"]

    assert MapSet.new(Enum.map(checked.effective_capabilities, & &1["key"])) ==
             MapSet.new([@memory, @chat, @realm, @connect])

    start_supervised!(Jidoka.Runtime.Supervisor)
    assert {:ok, %{definition_version: 1, residency: :active}} = Jidoka.activate_agent(stored.id)
    assert :ok = Jidoka.hibernate_agent(stored.id)
    assert {:ok, %{definition_version: 1, residency: :active}} = Jidoka.activate_agent(stored.id)
  end

  test "round-trips a configured Timer and Browser without starting an Agent pool" do
    timer =
      plugin(
        @timer,
        fields(%{
          "interval" => 3_600_000,
          "signal_type" => "test.tick",
          "signal_data" => fields(%{"data" => "declared"})
        })
      )

    browser = plugin(@browser, fields(%{"headless" => true, "timeout" => 5_000}))
    stored = save("browser-timer", [timer, browser])

    assert plugin_data(stored.document, @timer) == timer["config"]
    assert plugin_data(stored.document, @browser) == browser["config"]
    assert {:ok, ^stored} = Jidoka.get_agent_definition(stored.id)
    assert Process.whereis(Jidoka.Jido) == nil
  end

  test "stores a Connect Action as a portable route" do
    assert {:ok, blank} = Jidoka.preview_agent_definition({:new, %{"id" => "connector-route"}})

    route = connector_route(@connect)

    document = put_in(blank.document, ["definition", "definition", "routes"], [route])
    assert {:ok, preview} = Jidoka.preview_agent_definition({:document, document})
    assert Enum.map(preview.effective_capabilities, & &1["key"]) == [@connect]
    assert {:ok, saved} = Jidoka.create_agent(preview.document)
    assert {:ok, ^saved} = Jidoka.get_agent_definition("connector-route")

    assert [saved_route] = get_in(saved.document, ["definition", "definition", "routes"])
    assert saved_route["handler"] == route["handler"]
  end

  test "rejects invalid Chat, duplicate plugins, and unavailable Action versions before a write" do
    original = save("chat-revision", [chat_plugin(["room-1"])])

    bad_plugin_lists = [
      [chat_plugin([])],
      [chat_plugin(["room-1"]), chat_plugin(["room-2"])],
      [plugin(%{@chat | "vsn" => 999}, fields(%{}))]
    ]

    for plugins <- bad_plugin_lists do
      assert {:error, %{code: :invalid_agent_definition, issues: [_ | _]}} =
               Jidoka.preview_agent_definition({:edit, original.id, %{"plugins" => plugins}})
    end

    route = connector_route(%{@connect | "vsn" => 999})

    document = put_in(original.document, ["definition", "definition", "routes"], [route])

    assert {:error, %{code: :invalid_agent_definition, issues: [_ | _]}} =
             Jidoka.revise_agent(original.id, document, expected_stream_version: 1)

    assert {:ok, [^original]} = Jidoka.agent_definition_history(original.id)
  end

  defp connector_route(ref) do
    %{
      "path" => "catalog.item.get",
      "handler" => %{"kind" => "action", "target" => ref},
      "as" => nil,
      "defaults" => fields(%{}),
      "reply" => nil,
      "state" => "unchanged"
    }
  end

  defp save(id, plugins) do
    assert {:ok, preview} =
             Jidoka.preview_agent_definition({:new, %{"id" => id, "plugins" => plugins}})

    assert {:ok, saved} = Jidoka.create_agent(preview.document)
    assert {:ok, ^saved} = Jidoka.get_agent_definition(id)
    assert saved
  end

  defp plugin(ref, config), do: %{"ref" => ref, "config" => config}

  defp plugin_data(document, ref) do
    document
    |> get_in(["definition", "definition", "plugins"])
    |> Enum.find_value(fn
      %{"provider" => ^ref, "data" => data} -> data
      _plugin -> nil
    end)
  end

  defp realm(name) do
    fields(%{"name" => tagged_atom(name), "profile" => tagged_atom(key_id("files"))})
  end

  defp chat_plugin(rooms) do
    client = fields(%{"adapter" => tagged_atom("fixture/chat-adapter"), "id" => "local"})

    connection =
      fields(%{
        "name" => tagged_atom("fixture/chat-connection"),
        "client" => client,
        "commands" => [tagged_atom("jido.chat/commands/send-message")],
        "rooms" => rooms
      })

    plugin(@chat, fields(%{"connections" => [connection]}))
  end

  defp fields(values) do
    %{
      "$type" => "map",
      "entries" =>
        for {key, value} <- Enum.sort(values) do
          %{"key" => tagged_atom(key_id(key)), "value" => value}
        end
    }
  end

  defp key_id("lookup"), do: "fixture/memory-lookup"
  defp key_id(key), do: "jidoka/keys/" <> key
  defp tagged_atom(id), do: %{"$type" => "atom", "id" => id, "vsn" => 1}
end
