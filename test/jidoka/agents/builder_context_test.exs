defmodule Jidoka.Agents.BuilderContextTest do
  use ExUnit.Case, async: true

  alias Jidoka.Agents.Builder.Context
  alias ReqLLM.Context, as: Messages

  @moduletag :unit

  defp read(id, path, content, start \\ 1) do
    output = %{"path" => path, "content" => content, "revision" => "r", "start_line" => start}
    Messages.tool_result_message("read", id, output, %{jido: %{call: id}})
  end

  defp tool(name, id, output), do: Messages.tool_result_message(name, id, output, %{})
  defp outputs(messages), do: Enum.map(messages, & &1.metadata.tool_output)

  test "keeps the newest read of the same lines and notes the older one" do
    messages = [
      read("a", "lib/a.ex", "old"),
      read("b", "lib/b.ex", "b"),
      read("c", "lib/a.ex", "new")
    ]

    assert [
             %{"omitted" => note, "path" => "lib/a.ex"},
             %{"content" => "b"},
             %{"content" => "new"}
           ] =
             messages |> Context.shape() |> outputs()

    assert note =~ "later read"
    assert [%{tool_call_id: "a", metadata: %{jido: %{call: "a"}}} | _] = Context.shape(messages)
  end

  test "keeps reads of different lines of one file" do
    messages = [read("a", "lib/a.ex", "top", 1), read("b", "lib/a.ex", "rest", 201)]

    assert [%{"content" => "top"}, %{"content" => "rest"}] =
             messages |> Context.shape() |> outputs()
  end

  test "notes every read of a file that a later edit changed" do
    changed = %{"operation" => "replace_text", "path" => "lib/a.ex", "revision" => "r2"}
    failed = %{"status" => "error", "error" => %{"type" => "tool_review_denied"}}

    messages = [
      read("a", "lib/a.ex", "top", 1),
      read("b", "lib/b.ex", "b"),
      tool("edit", "c", failed),
      tool("edit", "d", changed)
    ]

    assert [%{"omitted" => note}, %{"content" => "b"}, ^failed, ^changed] =
             messages |> Context.shape() |> outputs()

    assert note =~ "Read it again"
  end

  test "a denied or failed edit keeps the read it was based on" do
    failed = %{"status" => "error", "error" => %{"type" => "tool_review_denied"}}
    messages = [read("a", "lib/a.ex", "top"), tool("edit", "b", failed)]
    assert [%{"content" => "top"}, ^failed] = messages |> Context.shape() |> outputs()
  end

  test "sets large old results aside only when over the budget" do
    big = String.duplicate("x", 5_000)

    messages =
      for n <- 1..6, do: tool("grep", "g#{n}", %{"matches" => [%{"text" => big, "line" => n}]})

    assert messages |> Context.shape() |> outputs() == outputs(messages)

    budget = %{soft_bytes: 12_000, keep_recent: 2, stub_over_bytes: 1_000}
    shaped = Context.shape(messages, budget)

    assert [
             %{"omitted" => _},
             %{"omitted" => _},
             %{"omitted" => _},
             %{"omitted" => _},
             kept5,
             kept6
           ] =
             outputs(shaped)

    assert [kept5, kept6] == messages |> Enum.take(-2) |> outputs()
    assert Enum.map(shaped, & &1.tool_call_id) == Enum.map(messages, & &1.tool_call_id)
    assert Context.bytes(shaped) <= 12_000
  end
end
