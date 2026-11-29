defmodule JidokaLink.Operations.Inference do
  @moduledoc false

  @doc "Returns the registered inference operations."
  def operations do
    [
      local: [
        providers: 0,
        import_credentials: 0,
        aliases: 0,
        scan: 1,
        put_credential: 2,
        delete_credential: 1,
        put_alias: 2,
        delete_alias: 1,
        dictation_options: 0,
        dictation_model: 0,
        configure_dictation: 1,
        dictation_limits: 0,
        transcribe_dictation: 3
      ]
    ]
  end

  @doc "Dispatches an in-process inference configuration operation."
  def local(:dictation_options), do: Jidoka.dictation_options()
  def local(:dictation_model), do: Jidoka.dictation_model()
  def local(:dictation_limits), do: Jidoka.dictation_limits()
  def local(:providers), do: Jidoka.inference_provider_statuses()
  def local(:import_credentials), do: Jidoka.import_inference_environment_credentials()
  def local(:aliases), do: Jidoka.inference_model_aliases()
  def local({:scan, opts}), do: Jidoka.scan_inference(opts)
  def local({:put_credential, id, key}), do: Jidoka.put_inference_provider_credential(id, key)
  def local({:delete_credential, id}), do: Jidoka.delete_inference_provider_credential(id)
  def local({:put_alias, name, model}), do: Jidoka.put_inference_model_alias(name, model)
  def local({:delete_alias, name}), do: Jidoka.delete_inference_model_alias(name)
  def local({:configure_dictation, model}), do: Jidoka.configure_dictation(model)

  def local({:transcribe_dictation, model, bytes, duration_ms}),
    do: Jidoka.transcribe_dictation(model, bytes, duration_ms)
end
