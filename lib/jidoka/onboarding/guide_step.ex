defmodule Jidoka.Onboarding.GuideStep do
  @moduledoc false

  use Jido.Action,
    name: "jidoka_onboarding_guide_step",
    description: "Applies one validated first-run workflow update.",
    schema: Zoi.map()

  @impl true
  def run(params, %{agent_state: state}) do
    {:ok, Map.merge(state, params)}
  end
end
