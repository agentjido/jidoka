defmodule Jidoka.Inference.Assessment do
  @moduledoc "A display-safe summary of one transient inference scan."

  @enforce_keys [:findings, :models, :recommendation]
  defstruct [:findings, :models, :recommendation]

  @type finding :: %{
          required(:kind) => :provider | :harness | :local_model_server,
          required(:id) => atom(),
          required(:name) => String.t(),
          required(:status) => :configured | :ready | :detected | :unavailable,
          optional(:source) => :environment | :stored,
          optional(:model_count) => non_neg_integer()
        }

  @type model :: %{
          required(:id) => String.t(),
          required(:provider) => String.t(),
          required(:source) => :environment | :stored | :local
        }

  @type recommendation :: %{
          required(:source) => :environment | :stored | :local,
          required(:provider) => String.t(),
          required(:model) => String.t(),
          required(:label) => String.t(),
          required(:reason) => :capable_alias | :provider_preference
        }

  @type t :: %__MODULE__{
          findings: [finding()],
          models: [model()],
          recommendation: recommendation() | nil
        }
end
