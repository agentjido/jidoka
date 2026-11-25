defmodule Jidoka.Settings.Domain do
  @moduledoc false

  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource Jidoka.Settings.Setting
  end
end
