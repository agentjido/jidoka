defmodule Jidoka.Accounts.ProviderSignIn do
  @moduledoc false
  use Ash.Resource.Preparation
  require Ash.Query

  alias AshAuthentication.Strategy.OAuth2
  alias Jidoka.Accounts.AccessStore

  @impl true
  def prepare(query, opts, _context) do
    namespace = Keyword.fetch!(opts, :provider)
    user_info = Ash.Query.get_argument(query, :user_info)

    with subject when is_binary(subject) <- OAuth2.uid_from_user_info(user_info),
         :ok <- link_if_requested(query.context, namespace, subject),
         {:ok, owner, _binding} <- AccessStore.resolve(namespace, subject) do
      query
      |> Ash.Query.set_argument(:oauth_tokens, %{})
      |> Ash.Query.set_argument(:user_info, Map.delete(user_info, "email_verified"))
      |> Ash.Query.filter(id == ^owner.id and node_owner == true)
    else
      _other -> Ash.Query.filter(query, false)
    end
  end

  defp link_if_requested(%{jidoka_provider_link_owner: id}, namespace, subject) do
    case AccessStore.bind(namespace, subject, id) do
      {:ok, _binding} -> :ok
      {:error, _reason} = error -> error
    end
  end

  defp link_if_requested(_context, _namespace, _subject), do: :ok
end
