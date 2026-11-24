defmodule Jidoka.Realm.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource Jidoka.Realm.Profile
    resource Jidoka.Realm.Record
  end
end
