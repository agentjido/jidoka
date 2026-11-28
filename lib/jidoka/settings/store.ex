defmodule Jidoka.Settings.Store do
  @moduledoc "Closed persistence boundary for settings."

  require Ash.Query

  alias Jidoka.Settings.{Domain, Setting}

  @storage_error :settings_storage_error

  @doc "Writes a setting record."
  @spec put(map()) :: :ok | {:error, :settings_storage_error}
  def put(attrs) when is_map(attrs) do
    Setting
    |> Ash.Changeset.for_create(:put, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
    |> case do
      {:ok, _setting} -> :ok
      {:error, _reason} -> {:error, @storage_error}
    end
  end

  @doc "Reads a setting by scope and key."
  @spec get(atom(), String.t(), String.t()) ::
          {:ok, Setting.t()} | {:error, :setting_not_found | :settings_storage_error}
  def get(scope_type, scope_id, key) do
    Setting
    |> Ash.Query.filter(scope_type == ^scope_type and scope_id == ^scope_id and key == ^key)
    |> Ash.read_one(domain: Domain, authorize?: false)
    |> case do
      {:ok, nil} -> {:error, :setting_not_found}
      {:ok, setting} -> {:ok, setting}
      {:error, _reason} -> {:error, @storage_error}
    end
  end

  @doc "Lists the settings in a scope."
  @spec list(atom(), String.t()) :: {:ok, [Setting.t()]} | {:error, :settings_storage_error}
  def list(scope_type, scope_id) do
    Setting
    |> Ash.Query.filter(scope_type == ^scope_type and scope_id == ^scope_id)
    |> Ash.Query.sort(:key)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, settings} -> {:ok, settings}
      {:error, _reason} -> {:error, @storage_error}
    end
  end

  @doc "Removes a setting from the specified scope."
  @spec delete(atom(), String.t(), String.t()) :: :ok | {:error, :settings_storage_error}
  def delete(scope_type, scope_id, key) do
    Setting
    |> Ash.Query.filter(scope_type == ^scope_type and scope_id == ^scope_id and key == ^key)
    |> destroy_query()
  end

  @doc "Removes all settings in the specified scope."
  @spec delete_all(atom(), String.t()) :: :ok | {:error, :settings_storage_error}
  def delete_all(scope_type, scope_id) do
    Setting
    |> Ash.Query.filter(scope_type == ^scope_type and scope_id == ^scope_id)
    |> destroy_query()
  end

  defp destroy_query(query) do
    case Ash.bulk_destroy(query, :destroy, %{}, domain: Domain, authorize?: false) do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{} -> {:error, @storage_error}
    end
  end
end
