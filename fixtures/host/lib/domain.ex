defmodule Pickle.Domain do
  use Ash.Domain, otp_app: :pickle

  resources do
    resource Pickle.Note
    resource Pickle.Job
  end
end
