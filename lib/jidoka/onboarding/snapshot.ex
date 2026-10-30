defmodule Jidoka.Onboarding.Snapshot do
  @moduledoc "A safe view of the global onboarding workflow."

  @enforce_keys [:phase, :agent_name, :owner_registered?]
  defstruct [
    :phase,
    :agent_name,
    :started_at,
    :scan_completed_at,
    :connection,
    :connection_confirmed_at,
    :connection_verified_at,
    :owner_name,
    :owner_email,
    :completed_at,
    :owner_registered?
  ]

  @type connection :: %{
          source: :environment | :stored | :local,
          provider: String.t(),
          model: String.t()
        }

  @type t :: %__MODULE__{
          phase: :welcome | :owner_required | :connection_required | :provisioning | :complete,
          agent_name: String.t(),
          started_at: DateTime.t() | nil,
          scan_completed_at: DateTime.t() | nil,
          connection: connection() | nil,
          connection_confirmed_at: DateTime.t() | nil,
          connection_verified_at: DateTime.t() | nil,
          owner_name: String.t() | nil,
          owner_email: String.t() | nil,
          completed_at: DateTime.t() | nil,
          owner_registered?: boolean()
        }
end
