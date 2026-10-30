defmodule Jidoka.Inference do
  use Boundary,
    deps: [Jidoka.{Repo, Settings, Storage, Vault}],
    exports: [Assessment]

  @moduledoc """
  The single Jidoka boundary for model discovery and LLM inference.

  It separates the full model catalog from configured models and models that
  are available for the required Jidoka chat contract.
  """

  alias Jidoka.Inference.{
    Assessment,
    Assessor,
    Catalog,
    Client,
    Configuration,
    Credentials,
    Discovery,
    Probe,
    Selection
  }

  @type scan :: Jidoka.Inference.Scanner.scan()
  @type probe_error :: :incompatible_model | :timeout | :rate_limited | :unavailable
  @type catalog_model :: Catalog.model()

  defdelegate models(opts \\ []), to: Catalog
  defdelegate connected_models(opts \\ []), to: Catalog
  defdelegate available_models(opts \\ []), to: Catalog
  defdelegate configured_providers(), to: Catalog
  defdelegate configured_models(opts \\ []), to: Configuration, as: :models
  defdelegate configured_model(role, opts \\ []), to: Configuration, as: :fetch
  defdelegate configure_model(role, model, opts \\ []), to: Selection, as: :put

  defdelegate providers(), to: Credentials
  defdelegate fetch_provider(id), to: Credentials
  defdelegate provider_statuses(), to: Credentials, as: :statuses
  defdelegate put_provider_credential(provider, api_key), to: Credentials, as: :put
  defdelegate import_environment_credentials(), to: Credentials, as: :import_environment
  defdelegate delete_provider_credential(provider), to: Credentials, as: :delete
  defdelegate sync_credentials(), to: Credentials, as: :sync

  defdelegate local_model_servers(), to: Discovery
  defdelegate scan(), to: Discovery

  @spec assess(scan(), keyword()) :: Assessment.t()
  defdelegate assess(scan, opts \\ []), to: Assessor
  defdelegate usable?(scan, opts \\ []), to: Assessor

  @spec verify(String.t(), keyword()) :: :ok | {:error, probe_error()}
  defdelegate verify(model, opts \\ []), to: Probe
  defdelegate compatible?(model, opts \\ []), to: Probe

  defdelegate generate_text(model, messages, opts \\ []), to: Client
  defdelegate stream_text(model, messages, opts \\ []), to: Client
  defdelegate generate_object(model, messages, schema, opts \\ []), to: Client
  defdelegate embed(model, input, opts \\ []), to: Client
end
