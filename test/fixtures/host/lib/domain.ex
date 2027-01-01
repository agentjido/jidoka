defmodule Pickle.Domain do
  @moduledoc false

  use Ash.Domain, otp_app: :pickle

  resources do
    resource Pickle.Note
    resource Pickle.Job
  end
end
