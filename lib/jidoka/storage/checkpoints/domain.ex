defmodule Jidoka.Storage.Checkpoints.Domain do
  @moduledoc false

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Jidoka.Storage.Checkpoints.Record
  end
end
