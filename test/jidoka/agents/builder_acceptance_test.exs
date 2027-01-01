defmodule Jidoka.Agents.BuilderAcceptanceTest do
  @moduledoc """
  The Builder's acceptance case: find a defect, fix it with a reviewed edit,
  run the host's check and report. The model and the container are scripted.
  """

  use Jidoka.StorageCase, async: false

  alias JidokaTest.{BuilderHost, BuilderScript}

  @files %{
    "AGENTS.md" => "Run the test check before you report.\n",
    "lib/answer.ex" => "defmodule Answer do\n  def value, do: 41\nend\n",
    "test/answer_test.exs" => "assert Answer.value() == 42\n"
  }

  setup do
    BuilderHost.start!()
    start_supervised!(Jidoka.Runtime.headless_task_child())

    BuilderHost.configure_guest!({:succeeded, 0, "1 test, 0 failures"}, %{
      "test" => %{command: "mix test"}
    })

    realm = BuilderHost.create_realm!(@files)

    assert {:ok, builder} =
             Jidoka.create_agent_instance(
               "builder",
               "accept:#{System.unique_integer([:positive])}",
               definition_version: 1,
               state: %{workspace: %{realm_id: realm}}
             )

    %{owner: create_test_owner!(), realm: realm, builder: builder}
  end

  test "finds the defect, edits after approval, runs the check and reports", context do
    %{owner: owner, realm: realm, builder: builder} = context

    BuilderScript.install(fn message ->
      case {message.role, BuilderScript.output(message)} do
        {_role, nil} ->
          {:call, "glob", %{pattern: "**/*"}}

        {:tool, %{"paths" => _paths}} ->
          {:call, "read", %{path: "AGENTS.md"}}

        {:tool, %{"path" => "AGENTS.md", "content" => _content}} ->
          {:call, "grep", %{query: "41"}}

        {:tool, %{"matches" => _matches}} ->
          {:call, "read", %{path: "lib/answer.ex"}}

        {:tool, %{"path" => "lib/answer.ex", "content" => _content, "revision" => revision}} ->
          {:call, "edit",
           %{path: "lib/answer.ex", revision: revision, old_text: "41", new_text: "42"}}

        {:tool, %{"operation" => "replace_text"}} ->
          {:call, "run_check", %{name: "test"}}

        {:tool, %{"check" => "test", "status" => "succeeded"}} ->
          {:call, "bash", %{command: "git status --short"}}

        {:tool, %{"status" => "succeeded", "output" => output}} ->
          {:say, "Changed lib/answer.ex to return 42. The test check passed: " <> output}
      end
    end)

    assert {:ok, %{status: :waiting, id: operation}} =
             Jidoka.start_operation(builder.agent_id, "The answer test fails. Fix it.")

    # Nothing ran in the container and no file changed before the review.
    refute_received {:guest_run, _request}
    assert BuilderHost.file(realm, "lib/answer.ex") == @files["lib/answer.ex"]

    assert {:ok, [edit]} = Jidoka.list_decisions(owner)
    assert edit.prompt == "Approve edit of lib/answer.ex?"
    assert :ok = Jidoka.answer_decision(owner, edit, "approve")

    # The host's check ran without a review. The free command waits for one.
    assert_received {:guest_run, %{kind: :check, command: "mix test"}}
    refute_received {:guest_run, %{kind: :bash}}
    assert {:ok, %{status: :waiting}} = Jidoka.get_operation(operation)
    assert {:ok, [command]} = Jidoka.list_decisions(owner)
    assert command.prompt == "Approve bash: git status --short"

    assert {:ok, %{tool: "bash", arguments: %{"command" => "git status --short"}}} =
             Jidoka.get_decision_proposal(owner, command)

    assert :ok = Jidoka.answer_decision(owner, command, "approve")
    assert_received {:guest_run, %{kind: :bash, command: "git status --short"}}

    assert {:ok, %{status: :completed, result: %{"output" => report}}} =
             Jidoka.get_operation(operation)

    assert report =~ "The test check passed: 1 test, 0 failures"
    assert BuilderHost.file(realm, "lib/answer.ex") =~ "do: 42"
    assert BuilderHost.file(realm, "test/answer_test.exs") == @files["test/answer_test.exs"]

    # The record shows each step in order, for a person or another Agent.
    assert {:ok, %{entries: entries}} = Jidoka.get_operation_trace(operation)
    tools = for %{kind: "ai_tool_attempt", name: name} <- entries, do: name
    assert Enum.dedup(tools) == ~w(glob read grep read edit run_check bash)
    assert Enum.count(entries, &(&1.kind == "ai_review")) >= 2
  end
end
