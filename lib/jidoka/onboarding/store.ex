defmodule Jidoka.Onboarding.Store do
  @moduledoc "Closed persistence boundary for the global onboarding state."

  alias Jidoka.Onboarding.{Domain, State}

  @global_id "global"
  @storage_error :onboarding_storage_error

  @spec initialize() :: {:ok, State.t()} | {:error, :onboarding_storage_error}
  def initialize do
    State
    |> Ash.Changeset.for_create(:initialize_state, %{})
    |> Ash.create(
      domain: Domain,
      authorize?: false,
      upsert?: true,
      upsert_fields: [],
      return_skipped_upsert?: true,
      touch_update_defaults?: false
    )
    |> normalize()
  rescue
    _exception -> {:error, @storage_error}
  end

  @spec get() :: {:ok, State.t()} | {:error, :onboarding_storage_error}
  def get do
    case Ash.get(State, @global_id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} -> initialize()
      {:ok, %State{} = state} -> {:ok, state}
      {:error, _reason} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @spec update(State.t(), atom(), map()) ::
          {:ok, State.t()} | {:error, :onboarding_storage_error}
  def update(%State{} = state, action, attrs) when is_atom(action) and is_map(attrs) do
    state
    |> Ash.Changeset.for_update(action, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
    |> normalize()
  rescue
    _exception -> {:error, @storage_error}
  end

  defp normalize({:ok, %State{} = state}), do: {:ok, state}
  defp normalize({:error, _reason}), do: {:error, @storage_error}
end
