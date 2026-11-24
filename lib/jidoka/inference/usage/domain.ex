defmodule Jidoka.Inference.Usage.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource Jidoka.Inference.Usage.Request
  end
end
