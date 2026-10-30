defmodule Jidoka.Mailer do
  use Boundary, deps: []

  use Swoosh.Mailer, otp_app: :jidoka
end
