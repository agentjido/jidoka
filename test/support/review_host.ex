defmodule JidokaTest.ReviewHost do
  @moduledoc false

  @behaviour Jidoka.Runtime.DecisionPolicy

  def agents, do: [{"review", JidokaTest.Agents.ReviewAgent}]

  def start! do
    previous = Application.get_env(:jidoka, :decision_policy)
    Application.put_env(:jidoka, :decision_policy, __MODULE__)

    ExUnit.Callbacks.on_exit(fn ->
      if previous,
        do: Application.put_env(:jidoka, :decision_policy, previous),
        else: Application.delete_env(:jidoka, :decision_policy)
    end)

    ExUnit.Callbacks.start_supervised!({Jidoka.Agents.Declarations, {__MODULE__, :fixture}})
    ExUnit.Callbacks.start_supervised!(Jidoka.Jido)
  end

  def request(id, type \\ "review.start") do
    Jido.Signal.new!(type, %{input: "private draft"}, source: "/fixture", id: id)
  end

  @impl true
  def describe(%{definition_id: id, path: [step]})
      when id in ["review", "drafts"] and step in ["draft", "release"] do
    choices =
      for label <- ["approve", "revise"], into: %{} do
        {label, {"review.answer", %{choice: label, ticket: "private-match"}}}
      end

    {:ok, %{prompt: "Approve #{step}?", choices: choices, evidence: ["draft:42"]}}
  end

  def describe(_), do: :ignore

  @impl true
  def authorize?(:reviewer, _action, _decision), do: true
  def authorize?(:observer, :list, _decision), do: true
  def authorize?(_, _, _), do: false
end
