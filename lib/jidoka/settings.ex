defmodule Jidoka.Settings do
  use Boundary,
    deps: [Jidoka.{Repo, Storage}]

  @moduledoc """
  Durable system and user settings.

  Keys are stored as canonical strings. Values are stored as JSON data inside
  a small envelope. Credentials, secrets, and discovered capability inventory
  do not belong in this store.

  This module is a low-level persistence boundary. The module that owns a
  setting must also own its key, value shape, default, and schema changes.
  """

  alias Jidoka.Settings.{Setting, Store}

  @system_scope_id "global"
  @value_key "value"
  @max_value_bytes 1_000_000
  @key_pattern ~r/^[a-z][a-z0-9]*(?:[._-][a-z0-9]+)*$/
  @storage_error :settings_storage_error

  @type scope :: :system | {:user, String.t()}
  @type error ::
          :invalid_key
          | :invalid_scope
          | :invalid_options
          | :invalid_value
          | :invalid_schema_version
          | :invalid_updated_by
          | :setting_not_found
          | :settings_storage_error

  @doc "Stores one user setting for a stable user ID."
  @spec put_for_user(String.t(), String.t(), term(), keyword()) :: :ok | {:error, error()}
  def put_for_user(user_id, key, value, opts \\ [])

  def put_for_user(user_id, key, value, opts) when is_binary(user_id) do
    with :ok <- validate_options(opts) do
      put(key, value, Keyword.put(opts, :scope, {:user, user_id}))
    end
  end

  def put_for_user(_user_id, _key, _value, _opts), do: {:error, :invalid_scope}

  @doc "Returns one user setting for a stable user ID."
  @spec get_for_user(String.t(), String.t()) :: {:ok, term()} | {:error, error()}
  def get_for_user(user_id, key) when is_binary(user_id),
    do: get(key, scope: {:user, user_id})

  def get_for_user(_user_id, _key), do: {:error, :invalid_scope}

  @doc "Resolves a user override before the system value."
  @spec resolve_for_user(String.t(), String.t(), keyword()) ::
          {:ok, term()} | {:error, error()}
  def resolve_for_user(user_id, key, opts \\ [])

  def resolve_for_user(user_id, key, opts) when is_binary(user_id) do
    with :ok <- validate_options(opts) do
      resolve(key, Keyword.put(opts, :user_id, user_id))
    end
  end

  def resolve_for_user(_user_id, _key, _opts), do: {:error, :invalid_scope}

  @doc "Lists user settings for a stable user ID."
  @spec list_for_user(String.t()) :: {:ok, map()} | {:error, error()}
  def list_for_user(user_id) when is_binary(user_id), do: list(scope: {:user, user_id})

  def list_for_user(_user_id), do: {:error, :invalid_scope}

  @doc "Deletes one user setting for a stable user ID."
  @spec delete_for_user(String.t(), String.t()) :: :ok | {:error, error()}
  def delete_for_user(user_id, key) when is_binary(user_id),
    do: delete(key, scope: {:user, user_id})

  def delete_for_user(_user_id, _key), do: {:error, :invalid_scope}

  @doc "Deletes all settings for a stable user ID."
  @spec delete_all_for_user(String.t()) :: :ok | {:error, error()}
  def delete_all_for_user(user_id) when is_binary(user_id) do
    with {:ok, :user, scope_id} <- normalize_scope({:user, user_id}) do
      Store.delete_all(:user, scope_id)
    end
  end

  def delete_all_for_user(_user_id), do: {:error, :invalid_scope}

  @doc "Stores one JSON-compatible value under a canonical string key."
  @spec put(String.t(), term(), keyword()) :: :ok | {:error, error()}
  def put(key, value, opts \\ [])

  def put(key, value, opts) when is_list(opts) do
    with :ok <- validate_options(opts),
         {:ok, key} <- normalize_key(key),
         {:ok, scope_type, scope_id} <- normalize_scope(Keyword.get(opts, :scope, :system)),
         {:ok, value} <- normalize_value(value),
         {:ok, schema_version} <- normalize_schema_version(Keyword.get(opts, :schema_version, 1)),
         {:ok, updated_by} <- normalize_updated_by(Keyword.get(opts, :updated_by)) do
      attrs = %{
        scope_type: scope_type,
        scope_id: scope_id,
        key: key,
        value: %{@value_key => value},
        schema_version: schema_version,
        updated_by: updated_by
      }

      Store.put(attrs)
    end
  end

  def put(_key, _value, _opts), do: {:error, :invalid_options}

  @doc "Returns one setting value from the requested scope."
  @spec get(String.t(), keyword()) :: {:ok, term()} | {:error, error()}
  def get(key, opts \\ [])

  def get(key, opts) when is_list(opts) do
    with :ok <- validate_options(opts),
         {:ok, key} <- normalize_key(key),
         {:ok, scope_type, scope_id} <- normalize_scope(Keyword.get(opts, :scope, :system)),
         {:ok, setting} <- Store.get(scope_type, scope_id, key) do
      setting_value(setting)
    end
  end

  def get(_key, _opts), do: {:error, :invalid_options}

  @doc "Resolves a user override before the system value and optional default."
  @spec resolve(String.t(), keyword()) :: {:ok, term()} | {:error, error()}
  def resolve(key, opts \\ [])

  def resolve(key, opts) when is_list(opts) do
    with :ok <- validate_options(opts) do
      case Keyword.get(opts, :user_id) do
        nil -> system_value_or_default(key, opts)
        user_id -> user_value_or_system(key, user_id, opts)
      end
    end
  end

  def resolve(_key, _opts), do: {:error, :invalid_options}

  @doc "Lists one scope as a map of string keys to JSON-compatible values."
  @spec list(keyword()) :: {:ok, map()} | {:error, error()}
  def list(opts \\ [])

  def list(opts) when is_list(opts) do
    with :ok <- validate_options(opts),
         {:ok, scope_type, scope_id} <- normalize_scope(Keyword.get(opts, :scope, :system)),
         {:ok, settings} <- Store.list(scope_type, scope_id) do
      Enum.reduce_while(settings, {:ok, %{}}, &collect_setting/2)
    end
  end

  def list(_opts), do: {:error, :invalid_options}

  defp collect_setting(setting, {:ok, values}) do
    case setting_value(setting) do
      {:ok, value} -> {:cont, {:ok, Map.put(values, setting.key, value)}}
      {:error, _reason} = error -> {:halt, error}
    end
  end

  @doc "Deletes one setting. Deleting a missing setting succeeds."
  @spec delete(String.t(), keyword()) :: :ok | {:error, error()}
  def delete(key, opts \\ [])

  def delete(key, opts) when is_list(opts) do
    with :ok <- validate_options(opts),
         {:ok, key} <- normalize_key(key),
         {:ok, scope_type, scope_id} <- normalize_scope(Keyword.get(opts, :scope, :system)) do
      Store.delete(scope_type, scope_id, key)
    end
  end

  def delete(_key, _opts), do: {:error, :invalid_options}

  defp user_value_or_system(key, user_id, opts) do
    case get(key, scope: {:user, user_id}) do
      {:ok, value} -> {:ok, value}
      {:error, :setting_not_found} -> system_value_or_default(key, opts)
      {:error, _reason} = error -> error
    end
  end

  defp system_value_or_default(key, opts) do
    case get(key, scope: :system) do
      {:ok, value} -> {:ok, value}
      {:error, :setting_not_found} -> configured_default(opts)
      {:error, _reason} = error -> error
    end
  end

  defp configured_default(opts) do
    if Keyword.has_key?(opts, :default),
      do: {:ok, Keyword.fetch!(opts, :default)},
      else: {:error, :setting_not_found}
  end

  defp setting_value(%Setting{value: %{@value_key => value}}), do: {:ok, value}
  defp setting_value(_setting), do: {:error, @storage_error}

  defp validate_options(opts) do
    if Keyword.keyword?(opts), do: :ok, else: {:error, :invalid_options}
  end

  defp normalize_key(key) when is_binary(key) do
    if byte_size(key) <= 255 and Regex.match?(@key_pattern, key),
      do: {:ok, key},
      else: {:error, :invalid_key}
  end

  defp normalize_key(_key), do: {:error, :invalid_key}

  defp normalize_scope(:system), do: {:ok, :system, @system_scope_id}

  defp normalize_scope({:user, user_id}) when is_binary(user_id) do
    user_id = String.trim(user_id)

    if user_id != "" and byte_size(user_id) <= 255,
      do: {:ok, :user, user_id},
      else: {:error, :invalid_scope}
  end

  defp normalize_scope(_scope), do: {:error, :invalid_scope}

  defp normalize_value(value) do
    with {:ok, encoded} <- Jason.encode(value),
         true <- byte_size(encoded) <= @max_value_bytes,
         {:ok, normalized} <- Jason.decode(encoded) do
      {:ok, normalized}
    else
      _error -> {:error, :invalid_value}
    end
  end

  defp normalize_schema_version(version) when is_integer(version) and version > 0,
    do: {:ok, version}

  defp normalize_schema_version(_version), do: {:error, :invalid_schema_version}

  defp normalize_updated_by(nil), do: {:ok, nil}

  defp normalize_updated_by(updated_by) when is_binary(updated_by) do
    updated_by = String.trim(updated_by)

    if updated_by != "" and byte_size(updated_by) <= 255,
      do: {:ok, updated_by},
      else: {:error, :invalid_updated_by}
  end

  defp normalize_updated_by(_updated_by), do: {:error, :invalid_updated_by}
end
