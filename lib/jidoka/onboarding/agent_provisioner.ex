defmodule Jidoka.Onboarding.AgentProvisioner do
  @moduledoc false

  alias Jidoka.Actors
  alias Jidoka.Capabilities

  @actor_id "jido"

  @spec provision(String.t(), String.t()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def provision(name, model) when is_binary(name) and is_binary(model) do
    :global.trans({{__MODULE__, @actor_id}, self()}, fn -> do_provision(name, model) end)
  end

  defp do_provision(name, model) do
    with {:ok, document} <-
           Capabilities.instantiate_agent("jidoka/agents/react", %{
             id: @actor_id,
             name: name,
             model: model
           }),
         {:ok, actor} <- ensure_definition(document),
         {:ok, actor} <- ensure_enabled(actor) do
      {:ok, actor}
    end
  end

  defp ensure_definition(document) do
    case Actors.get(@actor_id) do
      {:ok, actor} -> align_definition(actor, document)
      {:error, :actor_not_found} -> Actors.create(document, activation: :lazy)
      {:error, _reason} = error -> error
    end
  end

  defp align_definition(%{stored: %{document: document}} = actor, document), do: {:ok, actor}

  defp align_definition(actor, document) do
    with {:ok, actor} <- ensure_disabled(actor),
         {:ok, actor} <-
           Actors.revise(@actor_id, document,
             expected_stream_version: actor.stored.stream_version,
             state_policy: :preserve
           ) do
      {:ok, actor}
    end
  end

  defp ensure_disabled(%{stored: %{enabled: false}} = actor), do: {:ok, actor}

  defp ensure_disabled(actor) do
    Actors.disable(@actor_id, expected_stream_version: actor.stored.stream_version)
  end

  defp ensure_enabled(%{stored: %{enabled: true}} = actor), do: {:ok, actor}

  defp ensure_enabled(actor) do
    Actors.enable(@actor_id, expected_stream_version: actor.stored.stream_version)
  end
end
