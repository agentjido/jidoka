defmodule Jidoka.Agents.RevisionsUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.{Agents, Storage}
  alias Jidoka.Agents.{Domain, Draft, Revision}
  alias JidokaTest.DefinitionFixtures

  @agent "reviewer"
  @model "openai:gpt-5-mini"
  @time ~U[2026-12-01 08:00:00.000000Z]
  @fields %{
    "id" => @agent,
    "name" => "Reviewer",
    "prompt" => "Review releases.",
    "model" => @model
  }
  @opts [domain: Domain, authorize?: false]

  test "validates the candidate and treats only an identical first revision as a create replay" do
    document = DefinitionFixtures.document(@agent, "Reviewer")
    read(nil)
    expect_append(document, 1)

    assert {:ok, %{id: @agent, document: ^document, stream_version: 1, created_at: @time} = saved} =
             Agents.create(document)

    read(revision(document, 1))
    assert {:ok, ^saved} = Agents.create(document)

    read(revision(document, 2))
    assert {:error, :agent_already_exists} = Agents.create(document)

    assert {:error, :reserved_agent} = Agents.create(%{document | "id" => "operator"})

    assert {:error, :agent_identity_mismatch} =
             Agents.revise("other", document, expected_stream_version: 1)

    assert {:error, :invalid_expected_stream_version} = Agents.revise(@agent, document, [])
  end

  test "returns the competing revision only for the same reviewed change" do
    old = DefinitionFixtures.document(@agent, "Reviewer")
    updated = DefinitionFixtures.document(@agent, "Release Reviewer")
    read(revision(old, 1))

    expect(Ash, :create, fn Revision, %{version: 2, document: ^updated}, _opts ->
      {:error, :unique_conflict}
    end)

    read(revision(updated, 2))

    assert {:ok, %{definition_version: 2, document: ^updated}} =
             Agents.revise(@agent, updated, expected_stream_version: 1)

    read(revision(updated, 3))

    assert {:error, {:agent_stream_conflict, 3}} =
             Agents.revise(@agent, updated, expected_stream_version: 1)
  end

  test "restores the exact prior definition as a new revision and records its source" do
    first = DefinitionFixtures.document(@agent, "Original")
    current = DefinitionFixtures.document(@agent, "Current")
    read(revision(current, 3))
    read(revision(first, 1))
    read(revision(current, 3))
    expect_append(first, 4, 1)

    assert {:ok,
            %{
              definition_version: 4,
              stream_version: 4,
              document: ^first,
              restored_from_definition_version: 1
            }} = Agents.restore(@agent, 1, expected_stream_version: 3)

    assert {:error, :invalid_agent_definition_version} = Agents.restore(@agent, 0, [])
  end

  test "opens and previews the exact editor revision and writes the requested fields" do
    document = DefinitionFixtures.document(@agent, "Original")
    initial = revision(document, 2)
    read(initial)

    assert {:ok, %{definition_version: 2, stream_version: 2, fields: %{"name" => "Original"}}} =
             Agents.editor(@agent)

    read(initial)

    assert {:ok, %{base_stream_version: 2, changed_fields: fields, document: edited}} =
             Agents.preview({:edit, @agent, %{"name" => "Edited"}})

    assert ["name"] in fields
    assert edited["name"] == "Edited"

    read(initial)
    read(initial)
    expect_append(edited, 3)

    assert {:ok, %{document: ^edited, stream_version: 3}} =
             Agents.revise_fields(@agent, 2, %{"name" => "Edited"})
  end

  test "a saved account stays outside the document and cannot follow a different model" do
    doc = chat_document()
    bound = %{revision(doc, 2) | inference_connection_id: "owner:research"}
    read(bound)

    assert {:ok, %{fields: %{"inference_connection_id" => "owner:research"}}} =
             Agents.editor(@agent)

    read(bound)

    assert {:error, :inference_connection_denied} =
             Agents.revise(@agent, doc, expected_stream_version: 2)

    read(bound)

    assert {:error, :inference_connection_denied} =
             Agents.revise_fields(@agent, 2, %{"model" => "openai:gpt-4o"})

    read(bound)
    read(bound)

    assert {:ok, %{stream_version: 2, inference_connection_id: "owner:research", document: ^doc}} =
             Agents.revise_fields(@agent, 2, %{"model" => @model})
  end

  test "returns public history and trusted definition inspection for an exact version" do
    document = DefinitionFixtures.document(@agent, "Reviewer")
    first = revision(document, 1)
    restored = %{revision(document, 3) | restored_from: 1}

    expect(Ash, :read, fn %Ash.Query{resource: Revision, sort: [version: :asc]}, @opts ->
      {:ok, [first, restored]}
    end)

    assert {:ok,
            [
              %{definition_version: 1} = original,
              %{definition_version: 3, restored_from_definition_version: 1}
            ]} =
             Agents.history(@agent)

    refute Map.has_key?(original, :__struct__)
    read(first)

    assert {:ok, %Jido.Agent{name: "reviewer", signal_source: "/jidoka/agents/reviewer"}} =
             Agents.load_definition(@agent, 1)

    read(first)

    assert {:ok, %{version: 1, name: "Reviewer", plugins: [], realm_plugins: []}} =
             Agents.inspection_revision(@agent, 1)

    read(%{first | document: %{document | "definition" => %{}}})
    assert {:error, :agent_definition_unavailable} = Agents.load_definition(@agent, 1)

    read(nil)
    assert {:error, :agent_definition_version_not_found} = Agents.load_definition(@agent, 2)
  end

  test "creates a testable Chat Agent and rejects unsupported input" do
    read(nil)

    expect(Ash, :create, fn Revision,
                            %{version: 1, agent_id: @agent, document: document},
                            _opts ->
      {:ok, revision(document, 1)}
    end)

    assert {:ok, %{document: document}} = Agents.create_chat(@fields)
    assert {:ok, %{prompt: "Review releases.", model: @model}} = Agents.test_profile(document)

    path = ["definition", "definition", "plugins"]
    [plugin] = get_in(document, path)

    for plugins <- [
          [%{"provider" => %{"id" => "extra"}}, plugin],
          [put_in(plugin, ["data", "tools"], [%{"id" => "tool"}])]
        ] do
      candidate = put_in(document, path, plugins)
      assert %{"model" => @model} = Agents.Definition.model_config(candidate)
      assert {:error, :unsupported_test_agent} = Agents.test_profile(candidate)
    end

    assert {:error, :unsupported_test_agent} =
             Agents.test_profile(DefinitionFixtures.document(@agent, "Other"))

    assert {:error, :invalid_model} = Agents.create_chat(%{@fields | "model" => :invalid})
    assert {:error, :invalid_input} = Agents.create_chat(%{@fields | "prompt" => ""})
    assert {:error, :invalid_input} = Agents.create_chat(%{})

    read(nil)
    assert {:error, :model_required} = Agents.create_chat(Map.delete(@fields, "model"))
  end

  test "resolves an exact ID or offers choices for a name shared by more than one Agent" do
    doc = chat_document()
    other = %{doc | "id" => "second"}
    repo = Storage.repo()

    expect(repo, :all, 4, fn %Ecto.Query{from: %{source: {"jidoka_agent_revision", nil}}} ->
      [revision(doc, 2), revision(other, 1), revision(%{doc | "id" => "operator"}, 1)]
    end)

    assert {:ok, %{choices: [%{id: @agent, name: "Reviewer"}, %{id: "second", name: "Reviewer"}]}} =
             Agents.resolve_chat_agent("  reviewer  " |> String.upcase())

    assert {:ok, %{agent: %{id: @agent, saved_revision: 2, fields: %{"schedules" => []}}}} =
             Agents.resolve_chat_agent(@agent)

    assert {:error, :agent_not_found} = Agents.resolve_chat_agent("operator")
    assert {:error, :agent_not_found} = Agents.resolve_chat_agent("missing")
    assert {:error, :invalid_input} = Agents.resolve_chat_agent(nil)
  end

  test "saves a proposal with its reviewed base, changed field, and rerun reference" do
    document = chat_document()
    read(revision(document, 3))
    repo = Storage.repo()

    expect(repo, :insert, fn draft ->
      assert %Draft{
               owner_id: "owner",
               room_id: "room_review",
               proposal: proposal,
               document: edited
             } = draft

      assert proposal["base"] == 3
      assert proposal["run_id"] == "run-first"
      assert is_binary(proposal["rerun_id"])

      assert proposal["changes"] == %{
               "prompt" => %{"before" => "Review releases.", "after" => "Review upgrades."}
             }

      assert {:ok, %{prompt: "Review upgrades."}} = Agents.test_profile(edited)
      {:ok, draft}
    end)

    assert {:ok, %{approved: false, version: 1, prompt: "Review upgrades."}} =
             Agents.propose_chat_revision(
               "owner",
               "room_review",
               @agent,
               3,
               %{"prompt" => "Review upgrades."},
               "run-first"
             )

    read(revision(document, 3))

    assert {:error, :no_revision_changes} =
             Agents.propose_chat_revision("owner", "room_review", @agent, 3, %{}, nil)

    read(revision(document, 3))

    assert {:error, {:agent_stream_conflict, 3}} =
             Agents.propose_chat_revision(
               "owner",
               "room_review",
               @agent,
               2,
               %{"name" => "Stale"},
               nil
             )
  end

  test "rebasing replays the reviewed fields on the latest document and keeps the rerun ID" do
    document = chat_document(%{@fields | "name" => "Latest name"})
    repo = Storage.repo()

    proposal = %{
      "base" => 1,
      "run_id" => "run",
      "rerun_id" => "same-rerun",
      "changes" => %{"prompt" => %{"before" => "Review releases.", "after" => "Review upgrades."}}
    }

    draft = %Draft{
      id: "draft",
      owner_id: "owner",
      room_id: "room_review",
      version: 1,
      proposal: proposal,
      document: document
    }

    expect(repo, :one, fn query ->
      assert query.from.source == {"jidoka_agent_drafts", Draft}
      draft
    end)

    read(revision(document, 3))
    read(revision(document, 3))

    expect(repo, :update_all, fn query, options ->
      assert Enum.flat_map(query.wheres, &Enum.map(&1.params, fn {value, _kind} -> value end)) ==
               ["owner", "room_review", "draft", 1]

      assert options[:inc] == [version: 1]
      updated = options[:set][:proposal]
      assert updated["base"] == 3
      assert updated["rerun_id"] == "same-rerun"
      assert updated["changes"] == proposal["changes"]

      send(
        self(),
        {:updated, %{draft | version: 2, proposal: updated, document: options[:set][:document]}}
      )

      {1, nil}
    end)

    expect(repo, :one, fn _query ->
      assert_received {:updated, updated}
      updated
    end)

    assert {:ok, %{version: 2, document: %{"name" => "Latest name"}, prompt: "Review upgrades."}} =
             Agents.rebase_chat_revision("owner", "room_review", "draft", 1)
  end

  defp chat_document(fields \\ @fields) do
    plugin = %{
      "ref" => %{"id" => "jido.ai/agent", "vsn" => 1},
      "config" => %{
        "reasoning" => %{"id" => "jido.ai/reasoning/react", "vsn" => 1},
        "config" => %{},
        "tools" => []
      }
    }

    assert {:ok, %{document: document}} =
             Agents.preview({:new, Map.put(fields, "plugins", [plugin])})

    document
  end

  defp read(record) do
    expect(Ash, :read_one, fn %Ash.Query{resource: Revision}, @opts -> {:ok, record} end)
  end

  defp expect_append(document, version, source \\ nil) do
    expect(Ash, :create, fn Revision, attrs, opts ->
      assert attrs == %{
               agent_id: @agent,
               document: document,
               version: version,
               restored_from: source
             }

      assert opts[:action] == :append
      assert opts[:authorize?] == false
      {:ok, %{revision(document, version) | restored_from: source}}
    end)
  end

  defp revision(document, version) do
    %Revision{agent_id: document["id"], document: document, version: version, inserted_at: @time}
  end
end
