defmodule Jidoka.Agents.DraftStoreUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.{Agents, Storage}
  alias Jidoka.Agents.{Draft, DraftStore, Revision}

  @owner "owner"
  @room "room_review"
  @id "draft-review"
  @agent "reviewer"
  @model "openai:gpt-5-mini"

  test "edits pending drafts at the expected version and preserves schedules" do
    repo = Storage.repo()
    schedule = %{"id" => "daily", "cron" => "0 9 * * *", "prompt" => "Review release state."}
    current = draft(document("Review.", [schedule]))
    edited = document("Review release notes.", nil)

    expect(repo, :one, fn query ->
      assert scoped_params(query) == [@owner, @room, @id, 1]
      current
    end)

    expect(repo, :update_all, fn query, options ->
      assert scoped_params(query) == [@owner, @room, @id, 1]
      assert options[:inc] == [version: 1]
      doc = options[:set][:document]
      assert doc["schedules"] == [schedule]
      send(self(), {:draft, %{current | version: 2, document: doc}})
      {1, nil}
    end)

    expect(repo, :one, fn query ->
      assert scoped_params(query) == [@owner, @room, @id]
      assert_received {:draft, updated}
      updated
    end)

    assert {:ok, %{version: 2, approved: false, prompt: "Review release notes.", model: @model}} =
             DraftStore.update(@owner, @room, @id, 1, edited)

    expect(repo, :one, fn _query -> nil end)
    assert {:error, :draft_conflict} = DraftStore.update(@owner, @room, @id, 1, edited)
    assert {:error, :invalid_input} = DraftStore.update(@owner, @room, @id, 0, edited)
  end

  test "lists scoped drafts with the approved revision and omits owner identity" do
    repo = Storage.repo()
    existing = draft(document("Review.", nil))

    expect(repo, :all, fn query ->
      assert scoped_params(query) == [@owner, @room]
      assert query.limit.expr == 10
      [existing, %{existing | approved: true, proposal: %{"base" => 3}}]
    end)

    assert {:ok, [pending, approved]} = DraftStore.list(@owner, @room)
    assert %{approved: false, approved_revision: nil, prompt: "Review.", model: @model} = pending
    assert %{approved: true, approved_revision: 4} = approved
    refute Map.has_key?(pending, :owner_id)
  end

  test "approval saves the reviewed definition and a replay reads its exact version" do
    repo = Storage.repo()
    document = document("Review.", nil)
    approved = %{draft(document) | approved: true, version: 2, proposal: %{"base" => 3}}
    old = %Revision{agent_id: @agent, version: 3, document: document}
    new = %{old | version: 4}

    for count <- [1, 0] do
      expect(repo, :transact, fn body -> body.() end)

      expect(repo, :update_all, fn query, options ->
        assert scoped_params(query) == [@owner, @room, @id, 2]
        assert options == [set: [approved: true]]
        {count, nil}
      end)

      expect(repo, :one, fn query ->
        assert scoped_params(query) == [@owner, @room, @id]
        approved
      end)

      if count == 1 do
        expect(Ash, :read_one, fn %Ash.Query{resource: Revision}, _opts -> {:ok, old} end)

        expect(Ash, :create, fn Revision, attrs, opts ->
          assert attrs == %{agent_id: @agent, document: document, restored_from: nil, version: 4}
          assert opts[:action] == :append
          {:ok, new}
        end)
      else
        expect(Ash, :read_one, fn %Ash.Query{resource: Revision, filter: filter}, _opts ->
          assert inspect(filter) =~ ~r/version == (?:\e\[\d+m)?4/
          {:ok, new}
        end)
      end

      assert {:ok, %{document: ^document, definition_version: 4}} =
               Agents.approve_chat_draft(@owner, @room, @id, 2)
    end
  end

  test "rejects approval for a stale draft and rejects rebasing an approved proposal" do
    repo = Storage.repo()

    approved = %{
      draft(document("Review.", nil))
      | approved: true,
        version: 2,
        proposal: %{"base" => 3}
    }

    expect(repo, :transact, fn body -> body.() end)
    expect(repo, :update_all, fn _query, _opts -> {0, nil} end)
    expect(repo, :one, 2, fn _query -> approved end)

    assert {:error, :draft_conflict} = Agents.approve_chat_draft(@owner, @room, @id, 1)
    assert {:error, :draft_conflict} = DraftStore.revision_proposal(@owner, @room, @id, 2)
    assert {:error, :invalid_input} = Agents.approve_chat_draft(@owner, @room, @id, 0)
  end

  defp scoped_params(query) do
    Enum.flat_map(query.wheres, &Enum.map(&1.params, fn {value, _type} -> value end))
  end

  defp draft(document) do
    %Draft{id: @id, owner_id: @owner, room_id: @room, document: document, version: 1}
  end

  defp document(prompt, schedules) do
    document = %{
      "id" => @agent,
      "definition" => %{
        "definition" => %{
          "plugins" => [
            %{"data" => %{"config" => %{"model" => @model, "instructions" => prompt}}}
          ]
        }
      }
    }

    if schedules, do: Map.put(document, "schedules", schedules), else: document
  end
end
