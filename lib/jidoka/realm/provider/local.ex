defmodule Jidoka.Realm.Provider.Local do
  @moduledoc false

  @behaviour Jidoka.Realm.Provider

  alias Jido.Realm.Host

  @default_realm_config %{"provider" => "local", "access" => "read_write"}

  @impl true
  def normalize_profile(config) when is_map(config) and not is_struct(config) do
    case Map.put_new(config, "access", "read_write") do
      %{"access" => access} = normalized
      when map_size(normalized) == 1 and access in ["read_only", "read_write"] ->
        {:ok, normalized}

      _ ->
        {:error, :invalid_realm_profile_config}
    end
  end

  def normalize_profile(_config), do: {:error, :invalid_realm_profile_config}

  @impl true
  def normalize_realm(config) when is_map(config) and not is_struct(config) do
    case Map.merge(@default_realm_config, config) do
      %{"provider" => "local", "access" => access} = normalized
      when map_size(normalized) == 2 and access in ["read_only", "read_write"] ->
        {:ok, normalized}

      _ ->
        {:error, :invalid_realm_config}
    end
  end

  def normalize_realm(_config), do: {:error, :invalid_realm_config}

  @impl true
  def open(realm, profile, opts) do
    with {:ok, root} <- storage_root(realm.id) do
      host_profile = %{provider: :local, checkout: root, policy: grants(realm, profile)}
      Host.open([id: realm.id, profile: host_profile] ++ opts)
    end
  end

  @impl true
  def binding(realm, profile) do
    with {:ok, root} <- storage_root(realm.id) do
      {:ok, [root: root, grants: grants(realm, profile)]}
    end
  end

  @impl true
  def inspection(realm, profile) do
    access =
      cond do
        realm.archived -> :blocked
        :write in grants(realm, profile) -> :read_write
        true -> :read_only
      end

    %{access: access, tree: tree_status(realm.id)}
  end

  defp tree_status(id) do
    with {:ok, root} <- root_path(id),
         {:ok, %{type: :directory}} <- File.lstat(root) do
      :present
    else
      {:error, :enoent} -> :not_created
      {:error, :realm_storage_unconfigured} -> :not_configured
      _other -> :unavailable
    end
  end

  defp storage_root(id) do
    with {:ok, root} <- root_path(id) do
      with :ok <- File.mkdir_p(root),
           {:ok, %{type: :directory}} <- File.lstat(root) do
        {:ok, root}
      else
        _other -> {:error, :realm_storage_unavailable}
      end
    end
  end

  defp root_path(id) do
    case Application.get_env(:jidoka, :data_root) do
      directory when is_binary(directory) and directory != "" ->
        {:ok, Path.expand(Path.join([directory, "realms", id]))}

      _other ->
        {:error, :realm_storage_unconfigured}
    end
  end

  defp grants(%{config: %{"access" => "read_write"}}, %{config: %{"access" => "read_write"}}),
    do: [:read, :write]

  defp grants(_realm, _profile), do: [:read]
end
