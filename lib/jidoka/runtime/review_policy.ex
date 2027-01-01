defmodule Jidoka.Runtime.ReviewPolicy do
  @moduledoc """
  A decision policy for tool reviews. The owner approves or denies each tool
  call that an Agent submits for review.

      config :jidoka, :decision_policy, Jidoka.Runtime.ReviewPolicy

  It describes only a review of one tool call. Write your own policy to
  describe the waits of your Flows or to let other people answer.
  """

  @behaviour Jidoka.Runtime.DecisionPolicy

  alias Jidoka.Accounts
  alias Jidoka.Accounts.User
  alias Jidoka.Runtime.Reviews

  @approved "jido.ai.review.approved"
  @denied "jido.ai.review.denied"

  @impl true
  def describe(%{agent_id: agent, operation_id: operation, events: events}) do
    with true <- Enum.sort(events) == [@approved, @denied],
         {:ok, review} <- Reviews.fetch(agent, operation) do
      {:ok,
       %{
         prompt: prompt(review),
         choices: %{"approve" => {@approved, review.match}, "deny" => {@denied, review.match}},
         evidence: [review.id]
       }}
    else
      _other -> :ignore
    end
  end

  @impl true
  def authorize?(%User{id: id, node_owner: true}, _action, _decision) do
    match?({:ok, %{id: ^id}}, Accounts.owner())
  end

  def authorize?({:human, id}, _action, _decision) when is_binary(id) do
    match?({:ok, %{id: ^id}}, Accounts.owner())
  end

  def authorize?(_caller, _action, _decision), do: false

  defp prompt(%{tool: tool, arguments: arguments}) do
    case arguments do
      %{"path" => path} when is_binary(path) ->
        "Approve #{tool} of #{String.slice(path, 0, 512)}?"

      %{"command" => command} when is_binary(command) ->
        "Approve #{tool}: #{String.slice(command, 0, 512)}"

      _other ->
        "Approve #{tool}?"
    end
  end
end
