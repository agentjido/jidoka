defmodule Jidoka.Onboarding.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource(Jidoka.Onboarding.State)
  end
end
