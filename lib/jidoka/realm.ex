defmodule Jidoka.Realm do
  use Boundary,
    deps: [Jidoka.{Repo, Storage}],
    exports: [Handle]

  @moduledoc """
  Manages durable Realm definitions and host-owned file trees.

  These are trusted host operations. Definitions live in the application
  database. File trees live under the Jidoka data directory and are opened
  independently of Agent processes.
  """

  alias Jido.Realm.Host
  alias Jidoka.Realm.{Handle, Profile, Provider, Store}

  @id_pattern ~r/\A[a-z0-9][a-z0-9_-]{0,63}\z/
  @default_id "default"

  @type definition :: %{
          id: String.t(),
          profile_id: String.t(),
          config: map(),
          archived: boolean(),
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }
  @type profile :: %{
          id: String.t(),
          name: String.t(),
          provider: String.t(),
          config: map(),
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }
  @type result(value) :: {:ok, value} | {:error, term()}

  @doc """
  Creates a Realm with a stable ID and a string-keyed configuration.

  Use `:profile_id` to select a profile. The default is `"local-files"`.
  The Realm's requested access is limited by the profile.
  """
  @spec create(String.t(), map(), keyword()) :: result(definition())
  def create(id, config \\ %{}, opts \\ []) do
    with :ok <- validate_id(id),
         {:ok, profile} <- creation_profile(opts),
         {:ok, provider} <- Provider.fetch(profile.provider),
         {:ok, config} <- provider.normalize_realm(config) do
      Store.create(id, profile.id, config)
    end
  end

  @doc "Reads the persisted definition, including archived definitions."
  @spec get(String.t()) :: result(definition())
  def get(id) do
    with :ok <- validate_id(id), do: Store.get(id)
  end

  @doc "Lists definitions in ID order, including archived definitions."
  @spec list() :: result([definition()])
  defdelegate list(), to: Store

  @doc "Replaces the configuration used by subsequent opens and bindings."
  @spec update(String.t(), map()) :: result(definition())
  def update(id, config) do
    with {:ok, realm} <- get(id),
         {:ok, profile} <- get_profile(realm.profile_id),
         {:ok, provider} <- Provider.fetch(profile.provider),
         {:ok, config} <- provider.normalize_realm(config) do
      Store.update(id, :configure, %{config: config})
    end
  end

  @doc "Creates a reusable profile with settings for a supported provider."
  @spec create_profile(String.t(), String.t(), String.t(), map()) :: result(profile())
  def create_profile(id, name, provider, config \\ %{}) do
    with :ok <- validate_profile_id(id),
         {:ok, attrs} <- profile_attributes(name, provider, config) do
      Store.create_profile(Map.merge(attrs, %{id: id, provider: provider}))
    end
  end

  @doc "Reads a Realm Profile by ID."
  @spec get_profile(String.t()) :: result(profile())
  def get_profile(id) do
    with :ok <- validate_profile_id(id), do: Store.get_profile(id)
  end

  @doc "Lists Realm Profiles in ID order."
  @spec list_profiles() :: result([profile()])
  defdelegate list_profiles(), to: Store

  @doc "Updates a named profile for future opens and bindings."
  @spec update_profile(String.t(), String.t(), map()) :: result(profile())
  def update_profile(id, name, config) do
    with {:ok, profile} <- get_profile(id),
         :ok <- editable_profile(profile),
         {:ok, attrs} <- profile_attributes(name, profile.provider, config) do
      Store.update_profile(id, attrs)
    end
  end

  @doc "Blocks new opens and bindings while preserving the file tree."
  @spec archive(String.t()) :: result(definition())
  def archive(id) do
    with :ok <- validate_id(id), do: Store.update(id, :set_archived, %{archived: true})
  end

  @doc "Makes an archived Realm available for new opens and bindings."
  @spec restore(String.t()) :: result(definition())
  def restore(id) do
    with :ok <- validate_id(id), do: Store.update(id, :set_archived, %{archived: false})
  end

  @doc "Opens the durable file tree for host use. The caller owns the handle by default."
  @spec open(String.t(), keyword()) :: result(Handle.t())
  def open(id, opts \\ []) do
    with :ok <- validate_open_options(opts),
         {:ok, realm, profile, provider} <- resolve(id),
         {:ok, resource} <- provider.open(realm, profile, opts) do
      {:ok, %Handle{id: id, resource: resource}}
    end
  end

  @doc """
  Returns trusted plugin options for an authorized Agent's named Realm.

  Resolve the binding again on activation. A binding already issued keeps
  its original access until its consumer discards it.
  """
  @spec binding(String.t()) :: result(keyword())
  def binding(id) do
    with {:ok, realm, profile, provider} <- resolve(id), do: provider.binding(realm, profile)
  end

  @doc "Inspects the saved Realm and profile without opening or creating its file tree."
  def inspection(%{profile_id: id} = realm, %{id: id, provider: name} = profile) do
    with :ok <- validate_id(realm.id),
         {:ok, provider} <- Provider.fetch(name) do
      {:ok, provider.inspection(realm, profile)}
    end
  end

  def inspection(_realm, _profile), do: {:error, :realm_profile_unavailable}

  @doc "Binds the default Realm, using the default profile to create it when necessary."
  @spec default_binding() :: result(keyword())
  def default_binding do
    case __MODULE__.binding(@default_id) do
      {:error, :realm_not_found} ->
        case create(@default_id) do
          {:ok, _realm} -> __MODULE__.binding(@default_id)
          {:error, :realm_already_exists} -> __MODULE__.binding(@default_id)
          {:error, _reason} = error -> error
        end

      result ->
        result
    end
  end

  def info(%Handle{resource: resource}), do: Host.info(resource)
  def read(%Handle{resource: resource}, path), do: Host.read(resource, relative_path(path))

  def write(%Handle{resource: resource}, path, content),
    do: Host.write(resource, relative_path(path), content)

  def mkdir(%Handle{resource: resource}, path), do: Host.mkdir(resource, relative_path(path))
  def delete(%Handle{resource: resource}, path), do: Host.delete(resource, relative_path(path))
  def list(%Handle{resource: resource}, path \\ "/"), do: Host.list(resource, relative_path(path))

  @doc "Closes the host handle and preserves the durable file tree."
  @spec close(Handle.t()) :: :ok | {:error, term()}
  def close(%Handle{resource: resource}), do: Host.close(resource)

  defp resolve(id) do
    with {:ok, realm} <- get(id),
         :ok <- available(realm),
         {:ok, profile} <- get_profile(realm.profile_id),
         {:ok, provider} <- Provider.fetch(profile.provider) do
      {:ok, realm, profile, provider}
    end
  end

  defp available(%{archived: true}), do: {:error, :realm_archived}
  defp available(%{archived: false}), do: :ok

  defp creation_profile([]), do: get_profile(Profile.default_id())
  defp creation_profile(profile_id: id), do: get_profile(id)
  defp creation_profile(_opts), do: {:error, :invalid_input}

  defp editable_profile(%{id: id}) do
    if id == Profile.default_id(), do: {:error, :default_realm_profile}, else: :ok
  end

  defp profile_attributes(name, provider, config) do
    with {:ok, name} <- validate_profile_name(name),
         {:ok, adapter} <- Provider.fetch(provider),
         {:ok, config} <- adapter.normalize_profile(config) do
      {:ok, %{name: name, config: config}}
    end
  end

  defp relative_path("/"), do: "."
  defp relative_path("/" <> path), do: path
  defp relative_path(path), do: path

  defp validate_id(id) when is_binary(id) do
    if Regex.match?(@id_pattern, id), do: :ok, else: {:error, :invalid_realm_id}
  end

  defp validate_id(_id), do: {:error, :invalid_realm_id}

  defp validate_profile_id(id) do
    case validate_id(id) do
      :ok -> :ok
      {:error, _reason} -> {:error, :invalid_realm_profile_id}
    end
  end

  defp validate_profile_name(name) when is_binary(name) do
    with true <- String.valid?(name) and not String.contains?(name, <<0>>),
         name = String.trim(name),
         true <- length(String.codepoints(name)) in 1..100 do
      {:ok, name}
    else
      false -> {:error, :invalid_realm_profile_name}
    end
  end

  defp validate_profile_name(_name), do: {:error, :invalid_realm_profile_name}

  defp validate_open_options([]), do: :ok
  defp validate_open_options(owner: owner) when is_pid(owner), do: :ok
  defp validate_open_options(_opts), do: {:error, :invalid_input}
end
