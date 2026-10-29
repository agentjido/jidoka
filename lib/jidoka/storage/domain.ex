defmodule Jidoka.Storage.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource Jidoka.Storage.JidoStore
  end
end
