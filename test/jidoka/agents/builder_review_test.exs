defmodule Jidoka.Agents.BuilderReviewTest do
  use Jidoka.StorageCase, async: false

  alias JidokaTest.{BuilderHost, BuilderScript}

  @source "defmodule Answer do\n  def value, do: 41\nend\n"

  setup do
    BuilderHost.start!()
    start_supervised!(Jidoka.Runtime.headless_task_child())
    realm = BuilderHost.create_realm!(%{"lib/answer.ex" => @source})

    assert {:ok, builder} =
             Jidoka.create_agent_instance(
               "builder",
               "review:#{System.unique_integer([:positive])}",
               definition_version: 1,
               state: %{workspace: %{realm_id: realm}}
             )

    # Read the file, propose one edit with the revision from the read, then report.
    BuilderScript.install(fn message ->
      case BuilderScript.output(message) do
        nil ->
          {:call, "read", %{path: "lib/answer.ex"}}

        %{"revision" => revision, "content" => _content} ->
          {:call, "edit",
           %{path: "lib/answer.ex", revision: revision, old_text: "41", new_text: "42"}}

        result ->
          {:say, "Edit result: " <> inspect(result)}
      end
    end)

    %{owner: create_test_owner!(), realm: realm, builder: builder}
  end

  test "an approved edit changes the file once", %{owner: owner, realm: realm, builder: builder} do
    assert {:ok, %{status: :waiting, id: operation}} =
             Jidoka.start_operation(builder.agent_id, "Make the answer 42.")

    assert BuilderHost.file(realm, "lib/answer.ex") == @source
    assert {:ok, [decision]} = Jidoka.list_decisions(owner)
    assert %{prompt: "Approve edit of lib/answer.ex?", choices: ["approve", "deny"]} = decision

    assert {:ok, %{tool: "edit", arguments: arguments}} =
             Jidoka.get_decision_proposal(owner, decision)

    assert %{"path" => "lib/answer.ex", "old_text" => "41", "new_text" => "42"} = arguments

    assert {:error, :forbidden} = Jidoka.get_decision_proposal(:stranger, decision)
    assert {:error, :forbidden} = Jidoka.answer_decision(:stranger, decision, "approve")
    assert BuilderHost.file(realm, "lib/answer.ex") == @source

    assert :ok = Jidoka.answer_decision(owner, decision, "approve")

    assert {:ok, %{status: :completed, result: %{"output" => output}}} =
             Jidoka.get_operation(operation)

    assert output =~ "replace_text"
    assert BuilderHost.file(realm, "lib/answer.ex") =~ "do: 42"

    assert {:ok, []} = Jidoka.list_decisions(owner)
    assert {:error, :stale_decision} = Jidoka.answer_decision(owner, decision, "approve")
  end

  test "a denied edit changes nothing and the Turn continues", context do
    %{owner: owner, realm: realm, builder: builder} = context

    assert {:ok, %{status: :waiting, id: operation}} =
             Jidoka.start_operation(builder.agent_id, "Make the answer 42.")

    assert {:ok, [decision]} = Jidoka.list_decisions(owner)
    assert :ok = Jidoka.answer_decision(owner, decision, "deny")

    assert {:ok, %{status: :completed, result: %{"output" => output}}} =
             Jidoka.get_operation(operation)

    assert output =~ "tool_review_denied"
    assert BuilderHost.file(realm, "lib/answer.ex") == @source
  end

  test "an approved edit does not overwrite a change made during review", context do
    %{owner: owner, realm: realm, builder: builder} = context

    assert {:ok, %{status: :waiting, id: operation}} =
             Jidoka.start_operation(builder.agent_id, "Make the answer 42.")

    assert {:ok, [decision]} = Jidoka.list_decisions(owner)
    other = String.replace(@source, "41", "83")
    BuilderHost.overwrite!(realm, "lib/answer.ex", other)

    assert :ok = Jidoka.answer_decision(owner, decision, "approve")

    assert {:ok, %{status: :completed, result: %{"output" => output}}} =
             Jidoka.get_operation(operation)

    # The model is told that the edit failed, and the other change remains.
    assert output =~ "error"
    assert BuilderHost.file(realm, "lib/answer.ex") == other
  end

  test "a cancelled operation changes nothing and cannot be answered", context do
    %{owner: owner, realm: realm, builder: builder} = context

    assert {:ok, %{status: :waiting, id: operation}} =
             Jidoka.start_operation(builder.agent_id, "Make the answer 42.")

    assert {:ok, [decision]} = Jidoka.list_decisions(owner)

    assert {:ok, %{status: :failed, result: %{"status" => "cancelled"}, waits: []}} =
             Jidoka.cancel_operation(operation)

    assert {:ok, %{status: :failed}} = Jidoka.get_operation(operation)
    assert {:error, :operation_finished} = Jidoka.cancel_operation(operation)
    assert {:error, :stale_decision} = Jidoka.answer_decision(owner, decision, "approve")
    assert {:ok, []} = Jidoka.list_decisions(owner)
    assert BuilderHost.file(realm, "lib/answer.ex") == @source
  end

  test "work that runs a model call returns at once and can be cancelled", context do
    %{owner: owner, realm: realm, builder: builder} = context

    BuilderScript.install(fn message ->
      case BuilderScript.output(message) do
        nil -> {:hold, {:call, "read", %{path: "lib/answer.ex"}}}
        _result -> {:say, "Read it."}
      end
    end)

    assert {:ok, %{status: status, id: operation}} =
             Jidoka.start_operation(builder.agent_id, "Read the file.", turn_id: "held", wait: 50)

    assert status in [:reserved, :running]
    assert_receive {:held, model}, 2_000

    # Reads and a repeat of the request do not wait for the Turn.
    assert {:ok, %{status: :running, id: ^operation}} =
             Jidoka.get_operation(operation, wait: false)

    assert {:ok, %{status: :running, id: ^operation}} =
             Jidoka.start_operation(builder.agent_id, "Read the file.", turn_id: "held", wait: 50)

    assert {:ok, %{id: ^operation}} = Jidoka.cancel_operation(operation)
    send(model, :release)

    assert {:ok, %{status: :failed, result: %{"status" => "cancelled"}}} =
             Jidoka.get_operation(operation)

    assert {:ok, []} = Jidoka.list_decisions(owner)
    assert BuilderHost.file(realm, "lib/answer.ex") == @source
  end

  test "an answer returns while the work continues, and a later wait can be cancelled", context do
    %{owner: owner, realm: realm, builder: builder} = context

    # Two edits in one Turn: the second waits for its own review.
    BuilderScript.install(fn message ->
      case BuilderScript.output(message) do
        nil ->
          {:call, "read", %{path: "lib/answer.ex"}}

        %{"content" => content, "revision" => revision} ->
          if content =~ "42",
            do:
              {:call, "edit",
               %{path: "lib/answer.ex", revision: revision, old_text: "42", new_text: "43"}},
            else:
              {:call, "edit",
               %{path: "lib/answer.ex", revision: revision, old_text: "41", new_text: "42"}}

        %{"operation" => "replace_text"} ->
          {:hold, {:call, "read", %{path: "lib/answer.ex"}}}

        result ->
          {:say, inspect(result)}
      end
    end)

    assert {:ok, %{status: :waiting, id: operation}} =
             Jidoka.start_operation(builder.agent_id, "Make the answer 43.")

    assert {:ok, [first]} = Jidoka.list_decisions(owner)
    assert {:ok, :pending} = Jidoka.answer_decision(owner, first, "approve", wait: 50)
    assert_receive {:held, model}, 2_000
    assert BuilderHost.file(realm, "lib/answer.ex") =~ "do: 42"
    send(model, :release)

    assert {:ok, %{status: :waiting}} = Jidoka.get_operation(operation)
    assert {:ok, [second]} = Jidoka.list_decisions(owner)
    assert second.wait_id != first.wait_id
    assert {:error, :stale_decision} = Jidoka.answer_decision(owner, first, "approve")

    assert {:ok, %{status: :failed, result: %{"status" => "cancelled"}}} =
             Jidoka.cancel_operation(operation)

    assert {:ok, []} = Jidoka.list_decisions(owner)
    assert BuilderHost.file(realm, "lib/answer.ex") =~ "do: 42"
  end

  test "a pending review survives a runtime restart", context do
    %{owner: owner, realm: realm, builder: builder} = context

    assert {:ok, %{status: :waiting, id: operation}} =
             Jidoka.start_operation(builder.agent_id, "Make the answer 42.")

    restart_jido!()

    assert {:ok, %{status: :waiting}} = Jidoka.get_operation(operation)
    assert {:ok, [decision]} = Jidoka.list_decisions(owner)
    assert :ok = Jidoka.answer_decision(owner, decision, "approve")
    assert {:ok, %{status: :completed}} = Jidoka.get_operation(operation)
    assert BuilderHost.file(realm, "lib/answer.ex") =~ "do: 42"
  end
end
