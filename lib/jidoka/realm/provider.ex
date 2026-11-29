defmodule Jidoka.Realm.Provider do
  @moduledoc false

  alias Jidoka.Realm
  alias Jidoka.Realm.Provider.Local

  @callback normalize_profile(map()) :: Realm.result(map())
  @callback normalize_realm(map()) :: Realm.result(map())
  @callback open(Realm.definition(), Realm.profile(), keyword()) ::
              Realm.result(Jido.Realm.Host.t())
  @callback binding(Realm.definition(), Realm.profile()) :: Realm.result(keyword())
  @callback inspection(Realm.definition(), Realm.profile()) :: map()

  @doc "Gets the configuration for the selected Realm provider."
  def fetch("local"), do: {:ok, Local}
  def fetch(_provider), do: {:error, :unsupported_realm_provider}
end
