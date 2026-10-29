defmodule Jidoka.Settings.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Settings.Setting)
  end
end
