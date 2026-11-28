defmodule Jidoka.Mailer do
  @moduledoc false

  use Boundary, deps: []

  use Swoosh.Mailer, otp_app: :jidoka
end
