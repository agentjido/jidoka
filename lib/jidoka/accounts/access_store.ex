defmodule Jidoka.Accounts.AccessStore do
  @moduledoc false

  require Ash.Query
  require Logger

  alias Jidoka.Accounts.{Domain, IdentityBinding, LinkCredential, Store, User}

  @options [domain: Domain, authorize?: false]
  @lifetime_days 30

  @doc "Binds an external identity to the node owner."
  def bind(namespace, subject, owner_id)
      when is_binary(namespace) and is_binary(subject) and is_binary(owner_id) do
    attrs = %{strategy: namespace, subject: subject, user_id: owner_id}

    case Ash.create(IdentityBinding, attrs, @options) do
      {:ok, record} ->
        {:ok, record.id}

      {:error, _reason} ->
        case read_one(IdentityBinding, attrs) do
          {:ok, %IdentityBinding{revoked_at: nil, id: id}} -> {:ok, id}
          _other -> {:error, :identity_binding_conflict}
        end
    end
  end

  @doc "Resolves an external identity to its owner and binding."
  def resolve(namespace, subject) when is_binary(namespace) and is_binary(subject) do
    with {:ok, %IdentityBinding{user_id: owner_id, revoked_at: nil} = binding} <-
           read_one(IdentityBinding, %{strategy: namespace, subject: subject}),
         {:ok, %User{id: ^owner_id} = owner} <- Store.owner() do
      {:ok, owner, binding.id}
    else
      _other -> {:error, :unauthorized}
    end
  end

  def resolve(_namespace, _subject), do: {:error, :unauthorized}

  @doc "Revokes an external identity binding and its credentials."
  def revoke_binding(namespace, subject) do
    with {:ok, %IdentityBinding{} = binding} <-
           read_one(IdentityBinding, %{strategy: namespace, subject: subject}),
         {:ok, _binding} <-
           Ash.update(binding, %{revoked_at: DateTime.utc_now()},
             action: :revoke,
             domain: Domain,
             authorize?: false
           ) do
      Phoenix.PubSub.broadcast(
        Jidoka.PubSub,
        "identity-binding:" <> binding.id,
        :link_credential_revoked
      )
    else
      {:ok, nil} -> {:error, :not_found}
      {:error, _reason} -> {:error, :accounts_storage_error}
    end
  end

  @doc "Issues a scoped Link credential for the owner or a bound identity."
  def issue(owner_id, binding_id, label, transport, grants) do
    with :ok <- authorize_owner(owner_id, binding_id) do
      id = Ecto.UUID.generate()
      secret = :crypto.strong_rand_bytes(32)
      expires_at = DateTime.add(DateTime.utc_now(), @lifetime_days, :day)

      attrs = %{
        id: id,
        owner_id: owner_id,
        binding_id: binding_id,
        label: label,
        transport: transport,
        grants: grants,
        digest: :crypto.hash(:sha256, secret),
        expires_at: expires_at
      }

      case Ash.create(LinkCredential, attrs, @options) do
        {:ok, record} ->
          Logger.info("Issued Jidoka Link credential #{id} for #{transport}")

          {:ok,
           Map.put(
             summary(record),
             :token,
             "jlk_" <> id <> "." <> Base.url_encode64(secret, padding: false)
           )}

        {:error, _reason} ->
          {:error, :invalid_credential}
      end
    end
  end

  @doc "Lists credential metadata for the selected owner and binding."
  def list(owner_id, binding_id) do
    with :ok <- authorize_owner(owner_id, binding_id),
         {:ok, records} <- read(LinkCredential, %{owner_id: owner_id}) do
      {:ok, Enum.map(records, &summary/1)}
    end
  end

  def counts(owner_id) do
    bindings =
      IdentityBinding
      |> Ash.Query.filter(user_id == ^owner_id and is_nil(revoked_at))
      |> Ash.Query.select([:id, :strategy])

    now = DateTime.utc_now()

    case Ash.read(bindings, @options) do
      {:ok, records} ->
        ids = for %{id: id, strategy: "host:" <> _} <- records, do: id

        count_credentials(owner_id, ids, now)

      {:error, _reason} ->
        {:error, :accounts_storage_error}
    end
  end

  defp count_credentials(owner_id, ids, now) do
    LinkCredential
    |> Ash.Query.filter(
      owner_id == ^owner_id and is_nil(revoked_at) and expires_at > ^now and
        (is_nil(binding_id) or binding_id in ^ids)
    )
    |> Ash.count(@options)
    |> case do
      {:ok, count} -> {:ok, %{host_bindings: length(ids), link_credentials: count}}
      {:error, _reason} -> {:error, :accounts_storage_error}
    end
  end

  @doc "Revokes a credential that belongs to the selected owner and binding."
  def revoke(owner_id, binding_id, id) do
    with :ok <- authorize_owner(owner_id, binding_id),
         {:ok, %LinkCredential{} = record} <-
           read_one(LinkCredential, %{id: id, owner_id: owner_id}),
         {:ok, _credential} <-
           Ash.update(record, %{revoked_at: DateTime.utc_now()},
             action: :revoke,
             domain: Domain,
             authorize?: false
           ) do
      Logger.info("Revoked Jidoka Link credential #{record.id}")

      Phoenix.PubSub.broadcast(
        Jidoka.PubSub,
        "link-credential:" <> record.id,
        :link_credential_revoked
      )
    else
      _other -> {:error, :not_found}
    end
  end

  @doc "Resolves a Link bearer token for the requested transport."
  def authenticate("jlk_" <> <<id::binary-size(36), ".", encoded::binary-size(43)>>, transport) do
    with {:ok, secret} <- Base.url_decode64(encoded, padding: false),
         {:ok, credential} <- active(id),
         true <- credential.transport == transport,
         true <- Plug.Crypto.secure_compare(credential.digest, :crypto.hash(:sha256, secret)) do
      {:ok, summary(credential)}
    else
      _other -> {:error, :unauthorized}
    end
  end

  def authenticate(_token, _transport), do: {:error, :unauthorized}

  @doc "Checks whether a stored Link credential is active."
  def active?(id), do: match?({:ok, _credential}, active(id))

  defp active(id) do
    with {:ok, %LinkCredential{revoked_at: nil} = credential} <-
           read_one(LinkCredential, %{id: id}),
         :gt <- DateTime.compare(credential.expires_at, DateTime.utc_now()),
         :ok <- authorize_owner(credential.owner_id, credential.binding_id) do
      {:ok, credential}
    else
      _other -> {:error, :unauthorized}
    end
  end

  defp authorize_owner(owner_id, binding_id) do
    with {:ok, %User{id: ^owner_id}} <- Store.owner(),
         :ok <- authorize_binding(binding_id, owner_id) do
      :ok
    else
      _other -> {:error, :unauthorized}
    end
  end

  defp authorize_binding(nil, _owner_id), do: :ok

  defp authorize_binding(id, owner_id) do
    case read_one(IdentityBinding, %{id: id, user_id: owner_id}) do
      {:ok, %IdentityBinding{strategy: "host:" <> _, revoked_at: nil}} -> :ok
      _other -> {:error, :unauthorized}
    end
  end

  defp summary(record) do
    Map.take(record, [
      :id,
      :owner_id,
      :binding_id,
      :label,
      :transport,
      :grants,
      :expires_at,
      :revoked_at
    ])
  end

  defp read(resource, filter),
    do: resource |> Ash.Query.filter(^Map.to_list(filter)) |> Ash.read(@options)

  defp read_one(resource, filter),
    do: resource |> Ash.Query.filter(^Map.to_list(filter)) |> Ash.read_one(@options)
end
