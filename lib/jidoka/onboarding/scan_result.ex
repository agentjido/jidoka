defmodule Jidoka.Onboarding.ScanResult do
  @moduledoc "A transient, display-safe result from the deterministic system scan."

  alias Jidoka.Inference.Assessment
  alias Jidoka.Onboarding.Snapshot

  @enforce_keys [:snapshot, :findings, :models, :recommendation]
  defstruct [:snapshot, :findings, :models, :recommendation]

  @type t :: %__MODULE__{
          snapshot: Snapshot.t(),
          findings: [Assessment.finding()],
          models: [Assessment.model()],
          recommendation: Assessment.recommendation() | nil
        }
end
