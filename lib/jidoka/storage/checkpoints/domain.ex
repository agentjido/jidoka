defmodule Jidoka.Storage.Checkpoints.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource Jidoka.Storage.Checkpoints.Record
  end
end
