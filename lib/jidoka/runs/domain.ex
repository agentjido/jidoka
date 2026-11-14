defmodule Jidoka.Runs.Domain do
  @moduledoc false

  use Ash.Domain

  resources do
    resource Jidoka.Runs.BackgroundRun
    resource Jidoka.Runs.ApprovalRequest
  end
end
