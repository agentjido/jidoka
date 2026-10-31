defmodule Jidoka.Inference do
  use Boundary,
    deps: [Jidoka.{Repo, Settings, Storage, Vault}],
    exports: [Assessment]

  @moduledoc """
  The single Jidoka boundary for model discovery and LLM inference.

  It separates the full model catalog from configured models and models that
  are available for the required Jidoka chat contract.
  """

  @behaviour Jido.AI.InferenceClient

  alias Jidoka.Inference.{
    Assessment,
    Assessor,
    Catalog,
    Configuration,
    Credentials,
    Discovery,
    Executor,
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

  @impl Jido.AI.InferenceClient
  defdelegate generate_text(model, messages, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate stream_text(model, messages, opts \\ []), to: Executor

  defdelegate stream_text(model, messages, opts, on_chunk), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate generate_object(model, messages, schema, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate generate_image(model, prompt_or_messages, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate stream_image(model, prompt_or_messages, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate generate_video(model, content, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate query_video(model, task_id, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate wait_video(model, task_id, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate retrieve_video_file(model, file_id, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate upload_video_file(model, file_binary, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate stream_object(model, messages, schema, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate embed(model, input, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate rerank(model, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate compact_context(model, messages, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate evaluate(model, state, questions, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate evaluation_models(), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate ocr(model, document_binary, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate ocr_file(model, path, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate transcribe(model, audio, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate transcribe_detailed(model, audio, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate speak(model, text, opts \\ []), to: Executor

  @impl Jido.AI.InferenceClient
  defdelegate speak_detailed(model, text, opts \\ []), to: Executor
end
