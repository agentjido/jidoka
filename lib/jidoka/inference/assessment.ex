defmodule Jidoka.Inference.Assessment do
  @moduledoc "A display-safe summary of one transient inference scan."

  defstruct local_servers: [], findings: [], models: [], recommendation: nil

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
          required(:provider_name) => String.t(),
          required(:source) => :environment | :stored | :local | :harness,
          required(:capabilities) => map(),
          required(:execution) => map(),
          required(:released) => String.t() | nil
        }

  @type recommendation :: %{
          required(:source) => :environment | :stored | :local | :harness,
          required(:provider) => String.t(),
          required(:model) => String.t(),
          required(:reason) =>
            :configured_alias
            | :saved_key
            | :preferred_provider
            | :local_server
            | :agent_cli
            | :catalog_order
        }

  @type t :: %__MODULE__{
          local_servers: [map()],
          findings: [finding()],
          models: [model()],
          recommendation: recommendation() | nil
        }
end
