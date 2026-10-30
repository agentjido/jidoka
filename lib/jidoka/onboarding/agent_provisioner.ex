defmodule Jidoka.Onboarding.AgentProvisioner do
  @moduledoc false

  alias Jidoka.Agents
  alias Jidoka.Capabilities
  alias Jidoka.Inference

  @agent_id "jido"
  @model_role :fast

  @spec provision(String.t()) ::
          {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  def provision(name) when is_binary(name) do
    :global.trans({{__MODULE__, @agent_id}, self()}, fn -> do_provision(name) end)
  end

  defp do_provision(name) do
    with {:ok, model} <- Inference.configured_model(@model_role),
         {:ok, document} <-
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
