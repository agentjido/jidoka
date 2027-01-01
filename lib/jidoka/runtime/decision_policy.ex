defmodule Jidoka.Runtime.DecisionPolicy do
  @moduledoc """
  Host policy for a human decision. Configure the module as
  `:jidoka, :decision_policy`. Jidoka calls it again before each answer.
  Without this setting, nobody can list or answer a decision. Set
  `Jidoka.Runtime.ReviewPolicy` to let the owner review tool calls.

  Return `:ignore` for service events. For a human wait, map each choice to
  an event and its complete payload. Supply only public wording and opaque
  evidence references. Jidoka never includes the payloads in the inbox.
  """
  @type wait :: %{
          agent_id: String.t(),
          definition_id: String.t(),
          definition_version: pos_integer(),
          operation_id: String.t(),
          turn_id: String.t(),
          wait_id: String.t(),
          path: [String.t()],
          events: [String.t()]
        }

  @type decision :: %{
          agent_id: String.t(),
          definition_id: String.t(),
          definition_version: pos_integer(),
          operation_id: String.t(),
          turn_id: String.t(),
          wait_id: String.t(),
          revision: String.t(),
          prompt: String.t(),
          choices: [String.t()],
          evidence: [String.t()]
        }

  @type description :: %{
          prompt: String.t(),
          choices: %{required(String.t()) => {String.t(), map()}},
          evidence: [String.t()]
        }

  @doc "Returns public wording and the host reply for each choice, or ignores the wait."
  @callback describe(wait()) :: :ignore | {:ok, description()}

  @doc "Checks the current caller for the specified action on this decision."
  @callback authorize?(caller :: term(), action :: :list | :answer, decision()) ::
              boolean()
end
