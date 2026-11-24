defmodule Jidoka.Agents.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource Jidoka.Agents.Revision
  end
end
