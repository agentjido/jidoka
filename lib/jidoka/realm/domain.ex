defmodule Jidoka.Realm.Domain do
  @moduledoc false

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Jidoka.Realm.Profile
    resource Jidoka.Realm.Record
  end
end
