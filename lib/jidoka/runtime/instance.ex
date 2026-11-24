defmodule Jidoka.Runtime.Instance do
  @moduledoc false

  alias Jido.AgentServer
  alias Jido.AgentServer.Status
  alias Jidoka.Agents
  alias Jidoka.Runtime.Store

  @instance Jidoka.Jido
  @provenance "jidoka_runtime_definition_version"

  def activate(agent_id, version) do
    with {:ok, _} <- Agents.get(agent_id),
         {:ok, binding} <- Store.reserve(agent_id, version),
         {:ok, binding} <- finish_apply(binding),
         :ok <- requested_version(binding, version),
         {:ok, address} <- checkpoint(binding),
         {:ok, _worker} <- Jido.activate_agent(@instance, address) |> normalize() do
      status(binding, address)
    end
  end

  def get(agent_id) do
    with {:ok, binding} <- fetch_binding(agent_id),
         {:ok, address} <- address(agent_id) do
      status(binding, address)
    end
  end

  def hibernate(agent_id) do
    with {:ok, _} <- fetch_binding(agent_id),
         {:ok, address} <- address(agent_id) do
      stop(address)
    end
  end

  def apply_revision(agent_id, expected, target) do
    with {:ok, binding} <- fetch_binding(agent_id),
         {:ok, _target} <- stamped_definition(agent_id, target),
         {:ok, binding} <- prepare_apply(binding, expected, target),
         {:ok, binding} <- finish_apply(binding),
         {:ok, address} <- address(agent_id) do
      status(binding, address)
    end
  end

  def checkpoint(binding) do
    with {:ok, address} <- address(binding.agent_id),
         {:ok, definition} <- stamped_definition(binding.agent_id, binding.definition_version),
         :ok <- ensure_checkpoint(binding, address, definition),
         :ok <- confirm_checkpoint(binding) do
      {:ok, address}
    end
  end

  def address(agent_id), do: Jido.agent_address(@instance, agent_id) |> normalize()

  def worker(address), do: Jido.activate_agent(@instance, address) |> normalize()
  def result(address, turn_id), do: Jido.turn_result(@instance, address, turn_id)
  def acknowledge(address, turn_id), do: Jido.acknowledge_turn_result(@instance, address, turn_id)
  def jido_status(address), do: Jido.status(@instance, address)

  def stop(address) do
    case Jido.resolve_agent(@instance, address) do
      {:ok, pid} ->
        case AgentServer.stop(pid, :shutdown, 250) do
          {:ok, _snapshot} -> :ok
          {:error, _} -> {:error, :agent_busy}
        end

      {:error, :not_found} ->
        :ok

      {:error, _} ->
        {:error, :agent_busy}
    end
  catch
    :exit, _reason -> {:error, :agent_busy}
  end

  def finish_apply(%{target_version: nil} = binding), do: {:ok, binding}

  def finish_apply(binding) do
    %{agent_id: id, definition_version: from, target_version: to} = binding

    with {:ok, address} <- address(id),
         {:ok, expected} <- stamped_definition(id, from),
         {:ok, target} <- stamped_definition(id, to),
         :ok <- replace(address, expected, target),
         {:ok, updated} <-
           Store.update_binding(id, %{definition_version: from, target_version: to}, %{
             definition_version: to,
             target_version: nil,
             checkpoint_ready: true
           }) do
      {:ok, updated}
    else
      {:error, :incompatible_agent_state} = error ->
        case Store.update_binding(id, %{definition_version: from, target_version: to}, %{
               target_version: nil
             }) do
          {:ok, _} -> error
          {:error, _} = storage_error -> storage_error
        end

      {:error, _} = error ->
        error
    end
  end

  defp prepare_apply(
         %{definition_version: target, target_version: nil} = binding,
         target,
         target
       ),
       do: {:ok, binding}

  defp prepare_apply(
         %{target_version: target, definition_version: expected} = binding,
         expected,
         target
       ),
       do: {:ok, binding}

  defp prepare_apply(
         %{definition_version: expected, target_version: nil} = binding,
         expected,
         target
       ) do
    with {:ok, address} <- checkpoint(binding),
         %Status{work_state: :idle, queue_depth: 0, effects: :none} <- jido_status(address) do
      Store.prepare_apply(binding.agent_id, expected, target)
    else
      %Status{} -> {:error, :agent_busy}
      {:error, _} = error -> error
    end
  end

  defp prepare_apply(_binding, _expected, _target), do: {:error, :instance_revision_conflict}

  defp replace(address, expected, target) do
    case checkpoint_for(address, target) do
      {:ok, ^target} ->
        :ok

      _ ->
        with {:ok, ^expected} <- checkpoint_for(address, expected),
             :ok <- stop(address) do
          case Jido.replace_agent(@instance, address, target,
                 expected: expected,
                 state_policy: :preserve
               ) do
            {:ok, _} ->
              case checkpoint_for(address, target) do
                {:ok, ^target} -> :ok
                _ -> {:error, :agent_revision_change_pending}
              end

            {:error, %Jido.Error.ValidationError{}} ->
              {:error, :incompatible_agent_state}

            {:error, _} ->
              {:error, :agent_revision_change_pending}
          end
        else
          {:error, :agent_busy} = error -> error
          _ -> {:error, :agent_checkpoint_mismatch}
        end
    end
  end

  defp fetch_binding(agent_id) do
    with {:ok, _} <- Agents.get(agent_id),
         {:ok, binding} <- Store.find_binding(agent_id) do
      case binding do
        %{definition_version: version} when is_integer(version) -> {:ok, binding}
        _ -> {:error, :agent_instance_not_found}
      end
    end
  end

  defp requested_version(binding, version) when version in [nil, binding.definition_version],
    do: :ok

  defp requested_version(_binding, _version), do: {:error, :instance_revision_conflict}

  defp stamped_definition(id, version) do
    with {:ok, definition} <- Agents.load_definition(id, version) do
      # Jido restores stable Addresses through a loadable checkpoint origin.
      origin = definition.module || Jido.Agent

      {:ok,
       %{
         definition
         | module: origin,
           metadata: Map.put(definition.metadata, @provenance, version)
       }}
    end
  end

  defp ensure_checkpoint(binding, address, definition) do
    case checkpoint_for(address, definition) do
      {:ok, ^definition} ->
        :ok

      {:ok, _other} ->
        {:error, :agent_checkpoint_mismatch}

      {:error, :not_found} when not binding.checkpoint_ready ->
        with {:ok, _} <- Jido.create_agent(@instance, address, definition) |> normalize(),
             {:ok, ^definition} <- checkpoint_for(address, definition) do
          :ok
        else
          {:ok, _} -> {:error, :agent_checkpoint_mismatch}
          {:error, _} = error -> error
        end

      {:error, :not_found} ->
        {:error, :agent_checkpoint_missing}

      {:error, _} ->
        {:error, :agent_checkpoint_unavailable}
    end
  end

  defp checkpoint_for(address, definition) do
    case Jido.Persistence.load_agent_with_revision(@instance, definition.module, address.id,
           instance: @instance,
           partition: address.partition
         ) do
      {:ok, agent, _revision} -> {:ok, Jido.Agent.definition(agent)}
      {:error, _} = error -> error
    end
  end

  defp confirm_checkpoint(%{checkpoint_ready: true}), do: :ok

  defp confirm_checkpoint(binding) do
    with {:ok, _} <-
           Store.update_binding(
             binding.agent_id,
             %{definition_version: binding.definition_version, target_version: nil},
             %{checkpoint_ready: true}
           ) do
      :ok
    end
  end

  defp status(binding, address) do
    case jido_status(address) do
      %Status{} = status ->
        {:ok, view(binding, status.residency)}

      {:error, :not_found} when not binding.checkpoint_ready ->
        {:ok, view(binding, :unmaterialized)}

      {:error, _} ->
        {:error, :agent_runtime_unavailable}
    end
  end

  defp view(binding, residency) do
    %{
      agent_id: binding.agent_id,
      definition_version: binding.definition_version,
      target_definition_version: binding.target_version,
      residency: residency
    }
  end

  defp normalize({:ok, _} = result), do: result
  defp normalize({:error, _reason}), do: {:error, :agent_runtime_unavailable}
end
