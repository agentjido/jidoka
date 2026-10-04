defmodule Jidoka.Adapters.JidoRuntime do
  @moduledoc "Runs stored Agent definitions under the single Jidoka Jido instance."

  @behaviour Jidoka.Ports.AgentRuntime

  alias Jidoka.Adapters.Jido.Catalog
  alias Jidoka.{AgentResult, AgentSpec}

  @impl true
  def start(%AgentSpec{} = spec) do
    with {:ok, definition} <- Catalog.decode(spec.document),
         {:ok, ref} <- agent_ref(spec.identity) do
      case Jidoka.Jido.resolve_agent(ref) do
        {:error, :not_found} ->
          Jidoka.Jido.start_agent_ref(ref, definition,
            initial_state: spec.initial_state,
            restart: :transient
          )

        {:ok, pid} ->
          validate_live_definition(pid, definition)

        {:error, _reason} = error ->
          error
      end
    end
  end

  @impl true
  def stop(identity) when is_atom(identity) do
    with {:ok, ref} <- agent_ref(identity), do: Jidoka.Jido.stop_agent_ref(ref)
  end

  @impl true
  def resolve(identity) when is_atom(identity) do
    with {:ok, ref} <- agent_ref(identity), do: Jidoka.Jido.resolve_agent(ref)
  end

  @impl true
  def invoke(identity, signal_type, input, opts)
      when is_atom(identity) and is_binary(signal_type) and is_map(input) and is_list(opts) do
    with {:ok, ref} <- agent_ref(identity),
         {:ok, signal} <- Jido.Signal.new(signal_type, input, source: "/jidoka/runtime"),
         {:ok, committed} <- Jidoka.Jido.call(ref, signal, opts),
         snapshot <- Jidoka.Jido.snapshot(ref) do
      {:ok,
       %AgentResult{
         identity: identity,
         state: committed.state,
         revision: snapshot.state_version
       }}
    end
  end

  def invoke(_identity, _signal_type, _input, _opts), do: {:error, :invalid_invocation}

  defp validate_live_definition(pid, definition) do
    live_definition =
      pid
      |> Jido.AgentServer.agent()
      |> Jido.Agent.definition()

    if live_definition == definition,
      do: {:ok, pid},
      else: {:error, :agent_definition_conflict}
  end

  defp agent_ref(identity), do: Jidoka.Jido.agent_ref(Atom.to_string(identity))
end
