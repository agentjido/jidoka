defmodule Jidoka.Agents.View do
  @moduledoc false

  alias Jidoka.Agents.{DerivedAgent, Lowerer, StoredAgent}
  alias Jidoka.Runtime

  @doc false
  @spec new(StoredAgent.t(), keyword()) :: {:ok, Jidoka.Agents.agent_view()} | {:error, term()}
  def new(%StoredAgent{} = agent, opts) when is_list(opts) do
    with {:ok, derived} <- Lowerer.lower(agent) do
      observation = observe(derived, opts)
      {:ok, join(agent, derived, observation)}
    else
      {:error, reason} -> {:error, {:invalid_agent_projection, agent.id, reason}}
    end
  end

  @doc false
  @spec audit_agent(StoredAgent.t()) :: map()
  def audit_agent(%StoredAgent{} = agent) do
    %{enabled: agent.enabled, canonical: StoredAgent.canonical(agent)}
  end

  defp observe(%DerivedAgent{} = derived, opts) do
    with {:ok, runtime_input} <- DerivedAgent.runtime_input(derived) do
      case Runtime.observe(runtime_input, runtime_opts(opts)) do
        observation when is_map(observation) -> observation
        {:error, reason} -> unavailable_observation(reason)
      end
    else
      {:error, reason} -> unavailable_observation(reason)
    end
  end

  defp join(%StoredAgent{} = stored, %DerivedAgent{} = derived, observation) do
    runtime_error = joined_runtime_error(stored, observation)

    %{
      id: stored.id,
      name: stored.name,
      description: stored.description,
      source: :data_defined,
      status: agent_status(stored, observation, runtime_error),
      stored: %{
        document: derived.document,
        stream_version: stored.stream_version,
        definition_version: stored.definition_version,
        definition_status: stored.definition_status,
        provisioning_status: stored.provisioning_status,
        enabled: stored.enabled,
        activation: stored.activation
      },
      derived: %{
        contract: derived.contract,
        operations: DerivedAgent.operations(derived)
      },
      runtime: %{
        lifecycle: observation.lifecycle,
        materialized: observation.materialized,
        running: observation.running,
        state: observation.state,
        error: public_error(runtime_error)
      }
    }
  end

  defp joined_runtime_error(%StoredAgent{enabled: false, id: id}, %{
         materialized: true,
         error: nil
       }),
       do: {:agent_disabled_member, id}

  defp joined_runtime_error(_stored, observation), do: observation.error

  defp agent_status(%StoredAgent{provisioning_status: :pending}, _observation, _error),
    do: :pending

  defp agent_status(%StoredAgent{enabled: true}, %{lifecycle: :hibernated}, _error),
    do: :hibernated

  defp agent_status(_stored, _observation, error) when not is_nil(error), do: :unavailable
  defp agent_status(%StoredAgent{enabled: false}, %{lifecycle: :absent}, nil), do: :saved
  defp agent_status(%StoredAgent{enabled: true}, %{lifecycle: :absent}, nil), do: :pending
  defp agent_status(%StoredAgent{enabled: true}, %{lifecycle: :dormant}, nil), do: :dormant
  defp agent_status(%StoredAgent{enabled: true}, %{lifecycle: :running}, nil), do: :running
  defp agent_status(_stored, _observation, nil), do: :unavailable

  defp unavailable_observation(reason) do
    %{
      lifecycle: :unavailable,
      materialized: false,
      running: false,
      state: nil,
      error: reason
    }
  end

  defp runtime_opts(opts), do: Keyword.take(opts, [:jido, :timeout, :on_step, :context])

  defp public_error(nil), do: nil
  defp public_error(reason), do: %{"code" => error_code(reason)}

  defp error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code({code, _details}) when is_atom(code), do: Atom.to_string(code)
  defp error_code(_reason), do: "unavailable"
end
