defmodule Jidoka.Settings.Store do
  @moduledoc "Closed persistence boundary for settings."

  require Ash.Query

  alias Jidoka.Settings.{Domain, Setting}

  @storage_error :settings_storage_error

  @spec put(map()) :: :ok | {:error, :settings_storage_error}
  def put(attrs) when is_map(attrs) do
    Setting
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(
      domain: Domain,
      authorize?: false,
      upsert?: true,
      upsert_identity: :unique_scope_key,
      upsert_fields: [:value, :schema_version, :updated_by]
    )
    |> case do
      {:ok, _setting} -> :ok
      {:error, _reason} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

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
  rescue
    _exception -> {:error, @storage_error}
  end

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
  rescue
    _exception -> {:error, @storage_error}
  end

  @spec delete(Setting.t()) :: :ok | {:error, :settings_storage_error}
  def delete(%Setting{} = setting) do
    case Ash.destroy(setting, domain: Domain, authorize?: false) do
      :ok -> :ok
      {:ok, _setting} -> :ok
      {:error, _reason} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end
end
