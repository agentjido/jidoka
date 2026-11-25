defmodule Jidoka.Agents.Domain do
  @moduledoc false

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Jidoka.Agents.Revision
  end
end
