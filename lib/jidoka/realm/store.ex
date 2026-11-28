defmodule Jidoka.Realm.Store do
  @moduledoc false

  alias Jidoka.Realm.{Domain, Profile, Record}

  @opts [domain: Domain, authorize?: false]
  @realm_fields [:id, :profile_id, :config, :archived, :inserted_at, :updated_at]
  @profile_fields [:id, :name, :provider, :config, :inserted_at, :updated_at]

  @doc "Writes a new Realm definition."
  def create(id, profile_id, config) do
    attrs = %{id: id, profile_id: profile_id, config: config}
    insert(Record, attrs, :realm_not_found, :realm_already_exists)
  end

  @doc "Writes a new Realm profile."
  def create_profile(attrs) do
    insert(Profile, attrs, :realm_profile_not_found, :realm_profile_already_exists)
  end

  @doc "Reads a Realm definition by ID."
  def get(id), do: Record |> fetch(id, :realm_not_found) |> public_result()

  @doc "Reads a Realm profile by ID."
  def get_profile(id), do: Profile |> fetch(id, :realm_profile_not_found) |> public_result()

  @doc "Lists the saved Realm definitions."
  def list, do: list(Record)

  @doc "Lists the saved Realm profiles."
  def list_profiles, do: list(Profile)

  @doc "Writes an updated Realm definition."
  def update(id, action, attrs), do: update(Record, id, :realm_not_found, action, attrs)

  @doc "Writes an updated Realm profile."
  def update_profile(id, attrs),
    do: update(Profile, id, :realm_profile_not_found, :configure, attrs)

  defp insert(resource, attrs, missing, duplicate) do
    case Ash.create(resource, attrs, [action: :define] ++ @opts) do
      {:ok, record} ->
        {:ok, public(record)}

      {:error, _reason} ->
        case fetch(resource, attrs.id, missing) do
          {:ok, _existing} -> {:error, duplicate}
          {:error, _reason} -> {:error, :realm_storage_error}
        end
    end
  end

  defp list(resource) do
    case resource |> Ash.Query.sort(:id) |> Ash.read(@opts) do
      {:ok, records} -> {:ok, Enum.map(records, &public/1)}
      {:error, _reason} -> {:error, :realm_storage_error}
    end
  end

  defp update(resource, id, missing, action, attrs) do
    with {:ok, record} <- fetch(resource, id, missing) do
      case Ash.update(record, attrs, [action: action] ++ @opts) do
        {:ok, updated} -> {:ok, public(updated)}
        {:error, _reason} -> {:error, :realm_storage_error}
      end
    end
  end

  defp fetch(resource, id, missing) do
    case Ash.get(resource, id, @opts) do
      {:ok, record} ->
        {:ok, record}

      {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{}]}} ->
        {:error, missing}

      {:error, _reason} ->
        {:error, :realm_storage_error}
    end
  end

  defp public_result({:ok, record}), do: {:ok, public(record)}
  defp public_result({:error, _reason} = error), do: error

  defp public(%Record{} = record), do: Map.take(record, @realm_fields)
  defp public(%Profile{} = profile), do: Map.take(profile, @profile_fields)
end
