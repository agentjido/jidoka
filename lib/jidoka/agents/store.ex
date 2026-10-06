defmodule Jidoka.Agents.Store do
  @moduledoc """
  Closed persistence boundary for Agent definitions.

  Ash Resources, Ash errors, Repos, and adapter details must not leave this
  module or its backend modules.
  """

  import Ecto.Query, only: [from: 2]
  require Ash.Query

  alias Jidoka.Agents.{Agent, Domain, Error, StoredAgent}
  alias Jidoka.Agents.Legacy.Agent, as: LegacyAgent

  @doc "Returns one stored Agent."
  @spec get(String.t()) :: {:ok, StoredAgent.t()} | {:error, :agent_not_found | Error.t()}
  def get(id) when is_binary(id) do
    if valid_id?(id) do
      case Ash.get(Agent, id, domain: Domain, authorize?: false, not_found_error?: false) do
        {:ok, nil} -> compare_get(id, nil)
        {:ok, resource} -> compare_get(id, StoredAgent.from_record(resource))
        {:error, _error} -> {:error, Error.storage()}
      end
    else
      {:error, :agent_not_found}
    end
  rescue
    _exception -> {:error, Error.storage()}
  end

  def get(_id), do: {:error, :agent_not_found}

  @doc "Lists all stored Agents in identity order."
  @spec list() :: {:ok, [StoredAgent.t()]} | {:error, Error.t()}
  def list do
    Agent
    |> Ash.Query.sort(:id)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, resources} -> compare_list(:list, Enum.map(resources, &StoredAgent.from_record/1))
      {:error, _error} -> {:error, Error.storage()}
    end
  rescue
    _exception -> {:error, Error.storage()}
  end

  @doc "Lists enabled stored Agents in identity order."
  @spec enabled() :: {:ok, [StoredAgent.t()]} | {:error, Error.t()}
  def enabled do
    Agent
    |> Ash.Query.filter(enabled: true)
    |> Ash.Query.sort(:id)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, resources} -> compare_list(:enabled, Enum.map(resources, &StoredAgent.from_record/1))
      {:error, _error} -> {:error, Error.storage()}
    end
  rescue
    _exception -> {:error, Error.storage()}
  end

  defp compare_get(id, stored) do
    legacy =
      Jidoka.Data.repo()
      |> apply(:get, [LegacyAgent, id])
      |> then(fn
        nil -> nil
        record -> StoredAgent.from_record(record)
      end)

    cond do
      is_nil(stored) and is_nil(legacy) -> {:error, :agent_not_found}
      equal?(stored, legacy) -> {:ok, stored}
      true -> {:error, Error.legacy_read_mismatch(:get)}
    end
  end

  defp compare_list(operation, stored) do
    query =
      case operation do
        :list -> from(agent in LegacyAgent, order_by: agent.id)
        :enabled -> from(agent in LegacyAgent, where: agent.enabled, order_by: agent.id)
      end

    legacy =
      Jidoka.Data.repo()
      |> apply(:all, [query])
      |> Enum.map(&StoredAgent.from_record/1)

    if equal?(stored, legacy),
      do: {:ok, stored},
      else: {:error, Error.legacy_read_mismatch(operation)}
  end

  defp equal?(left, right) when is_list(left) and is_list(right) do
    Enum.map(left, &StoredAgent.comparable/1) == Enum.map(right, &StoredAgent.comparable/1)
  end

  defp equal?(%StoredAgent{} = left, %StoredAgent{} = right) do
    StoredAgent.comparable(left) == StoredAgent.comparable(right)
  end

  defp equal?(left, right), do: left == right

  defp valid_id?(id), do: byte_size(id) <= 64 and Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id)
end
