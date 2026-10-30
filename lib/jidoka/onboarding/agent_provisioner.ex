defmodule Jidoka.Onboarding.AgentProvisioner do
  @moduledoc false

  alias Jidoka.Agents
  alias Jidoka.Capabilities

  @agent_id "jido"

  @spec provision(String.t(), String.t()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  def provision(name, model) when is_binary(name) and is_binary(model) do
    :global.trans({{__MODULE__, @agent_id}, self()}, fn -> do_provision(name, model) end)
  end

  defp do_provision(name, model) do
    with {:ok, document} <-
           Capabilities.instantiate_agent("jidoka/agents/react", %{
             id: @agent_id,
             name: name,
             model: model
           }),
         {:ok, agent} <- ensure_definition(document),
         {:ok, agent} <- ensure_enabled(agent) do
      {:ok, agent}
    end
  end

  defp ensure_definition(document) do
    case Agents.get(@agent_id) do
      {:ok, agent} -> align_definition(agent, document)
      {:error, :agent_not_found} -> Agents.create(document, activation: :lazy)
      {:error, _reason} = error -> error
    end
  end

  defp align_definition(%{stored: %{document: document}} = agent, document), do: {:ok, agent}

  defp align_definition(agent, document) do
    with {:ok, agent} <- ensure_disabled(agent),
         {:ok, agent} <-
           Agents.revise(@agent_id, document,
             expected_stream_version: agent.stored.stream_version,
             state_policy: :preserve
           ) do
      {:ok, agent}
    end
  end

  defp ensure_disabled(%{stored: %{enabled: false}} = agent), do: {:ok, agent}

  defp ensure_disabled(agent) do
    Agents.disable(@agent_id, expected_stream_version: agent.stored.stream_version)
  end

  defp ensure_enabled(%{stored: %{enabled: true}} = agent), do: {:ok, agent}

  defp ensure_enabled(agent) do
    Agents.enable(@agent_id, expected_stream_version: agent.stored.stream_version)
  end
end
