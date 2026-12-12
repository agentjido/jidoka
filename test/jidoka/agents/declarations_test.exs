defmodule Jidoka.Agents.DeclarationsTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.Agents.{Declarations, Revision, Store}
  alias JidokaTest.Agents.ActionSessionAgent

  @moduletag :unit
  @id "embedded-maintainer"
  @entry {@id, ActionSessionAgent}

  def agents, do: Process.get(__MODULE__, [@entry])
  defp boot, do: Declarations.init({__MODULE__, :fixture_host})

  test "rejects invalid declarations before reading storage" do
    for {items, error} <- [
          {nil, {:invalid_agent_declarations, :expected_list}},
          {[:bad], {:invalid_agent_declarations, :expected_id_and_module}},
          {[{"", ActionSessionAgent}], {:invalid_agent_declaration, "", :invalid_agent_id}},
          {[{"operator", ActionSessionAgent}],
           {:invalid_agent_declaration, "operator", :reserved_agent}},
          {[@entry, @entry], {:invalid_agent_declaration, @id, :duplicate_agent_id}},
          {[{@id, __MODULE__.Missing}],
           {:invalid_agent_declaration, @id, :agent_module_unavailable}},
          {[{@id, String}], {:invalid_agent_declaration, @id, :expected_jido_agent}}
        ] do
      Process.put(__MODULE__, items)
      assert {:stop, ^error} = boot()
    end
  end

  test "saves once and rejects a different owner or module" do
    expect(Ash, :read_one, fn %{resource: Revision}, _ -> {:ok, nil} end)
    expect(Jidoka.Storage.repo(), :transact, fn body -> body.() end)

    expect(Ash, :create, fn Revision, %{agent_id: @id, version: 1} = attrs, _ ->
      row = Map.put(attrs, :inserted_at, ~U[2026-12-12 00:00:00Z])
      send(self(), {:saved, row})
      {:ok, row}
    end)

    assert {:ok, state} = boot()

    assert {:reply, ActionSessionAgent, ^state} =
             Declarations.handle_call({:module, @id}, nil, state)

    assert {:reply, [_ | _], ^state} = Declarations.handle_call(:entries, nil, state)
    assert_received {:saved, row}

    assert row.document["_jidoka_code_owner"] == %{
             "app" => "fixture_host",
             "module" => Atom.to_string(ActionSessionAgent)
           }

    expect(Ash, :read_one, 3, fn _, _ -> {:ok, row} end)
    assert {:ok, current} = Store.head(@id)
    assert {:error, :code_owned_agent} = Store.require_editable(current)
    assert {:ok, _} = boot()

    assert {:stop,
            {:agent_declaration_failed, @id,
             {:agent_declaration_conflict, "fixture_host", 1, :different_code_owner}}} =
             Declarations.init({__MODULE__, :other})

    other = put_in(row, [:document, "_jidoka_code_owner", "module"], "Elixir.Other")
    expect(Ash, :read_one, fn _, _ -> {:ok, other} end)

    assert {:stop,
            {:agent_declaration_failed, @id,
             {:agent_declaration_conflict, "fixture_host", 1, :different_agent_module}}} = boot()
  end

  test "adopts an equivalent Studio definition and rejects unreadable definitions" do
    doc =
      JidokaTest.DefinitionFixtures.document(@id, "Studio title", %{
        "id" => "fixture/action-session",
        "vsn" => 1
      })

    row = %{
      agent_id: @id,
      version: 4,
      document: doc,
      inserted_at: ~U[2026-12-12 00:00:00Z],
      restored_from: nil
    }

    expect(Ash, :read_one, fn _, _ -> {:ok, row} end)
    expect(Jidoka.Storage.repo(), :transact, fn body -> body.() end)

    expect(Ash, :create, fn Revision,
                            %{version: 5, document: %{"name" => "Studio title"}} = attrs,
                            _ ->
      {:ok, Map.put(attrs, :inserted_at, row.inserted_at)}
    end)

    assert {:ok, _} = boot()
    expect(Ash, :read_one, fn _, _ -> {:ok, %{row | document: %{}}} end)

    assert {:stop,
            {:agent_declaration_failed, @id,
             {:agent_declaration_conflict, :studio, 4, :saved_definition_unavailable}}} = boot()

    expect(Ash, :read_one, fn _, _ -> {:error, :unavailable} end)
    assert {:stop, {:agent_declaration_failed, @id, :agent_storage_error}} = boot()
    expect(Jidoka.Agents.Catalog, :open, fn _ -> raise ArgumentError, "bad catalog" end)
    assert {:stop, {:invalid_agent_catalog, "bad catalog"}} = boot()
  end
end
