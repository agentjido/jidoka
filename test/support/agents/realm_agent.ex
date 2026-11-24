defmodule JidokaTest.Agents.RealmAgent do
  @moduledoc false

  use Jido.Agent, name: "realm_fixture", plugins: [Jido.Realm.Plugin]

  realms do
    realm(:work, profile: :files)
  end
end
