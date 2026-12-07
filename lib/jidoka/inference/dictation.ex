defmodule Jidoka.Inference.Dictation do
  @moduledoc false

  alias Jidoka.Inference.{Catalog, Client, Credentials}
  alias Jidoka.Settings

  @setting "dictation.model"
  @scribe "elevenlabs:scribe_v2"
  @max_bytes 5_000_000
  @max_duration_ms 90_000

  @doc "Returns the maximum recording size and duration."
  def limits, do: %{bytes: @max_bytes, duration_ms: @max_duration_ms}

  @doc "Lists transcription models for which credentials are configured."
  def options do
    configured = Credentials.configured_sources()

    openai =
      for model <- LLMDB.models(:openai),
          Map.has_key?(configured, :openai),
          supported?(model),
          do: {"OpenAI · #{model.name || model.id}", reference(model)}

    if Map.has_key?(configured, :elevenlabs),
      do: openai ++ [{"ElevenLabs · Scribe v2", @scribe}],
      else: openai
  end

  @doc "Returns the configured transcription model and provider when available."
  def current do
    with {:ok, model} when is_binary(model) <- Settings.get(@setting),
         {:ok, resolved} <- resolve(model) do
      %{model: reference(resolved), provider: Catalog.provider_name(resolved.provider)}
    else
      _other -> nil
    end
  end

  @doc "Sets the transcription model or clears it when given an empty string."
  def configure(""), do: Settings.delete(@setting)

  def configure(model) do
    with {:ok, resolved} <- resolve(model) do
      Settings.put(@setting, reference(resolved))
    end
  end

  @doc "Transcribes a supported recording with the currently configured model."
  def transcribe(model, bytes, duration_ms)
      when is_binary(bytes) and byte_size(bytes) > 0 and byte_size(bytes) <= @max_bytes and
             is_integer(duration_ms) and duration_ms > 0 and duration_ms <= @max_duration_ms do
    with %{model: ^model} <- current(),
         {:ok, mime} <- media_type(bytes),
         {:ok, %{text: text}} when is_binary(text) <-
           Client.transcribe(model_input(model), {:binary, bytes, mime},
             total_timeout: 30_000,
             max_retries: 0
           ) do
      case String.trim(text) do
        "" -> {:error, :no_speech}
        transcript -> {:ok, transcript}
      end
    else
      nil -> {:error, :not_configured}
      %{model: _other} -> {:error, :configuration_changed}
      {:error, :invalid_recording} = error -> error
      _other -> {:error, :transcription_failed}
    end
  end

  def transcribe(_model, _bytes, _duration_ms), do: {:error, :invalid_recording}

  defp resolve(model) when is_binary(model) do
    with {:ok, %LLMDB.Model{provider: provider} = resolved} <- ReqLLM.model(model_input(model)),
         true <- supported?(resolved) and is_binary(Credentials.discovery_key(provider)) do
      {:ok, resolved}
    else
      _other -> {:error, :unsupported_model}
    end
  end

  defp resolve(_model), do: {:error, :unsupported_model}

  # The package's ElevenLabs adapter accepts this inline model. LLMDB has only
  # the provider's speech synthesis models in the locked catalog.
  defp model_input(@scribe), do: %{provider: :elevenlabs, id: "scribe_v2"}
  defp model_input(model), do: model

  defp supported?(%LLMDB.Model{provider: :elevenlabs, id: "scribe_v2"}), do: true

  defp supported?(%LLMDB.Model{
         provider: :openai,
         execution: %{transcription: %{supported: true}},
         retired: retired,
         catalog_only: catalog_only
       }) do
    !retired and !catalog_only
  end

  defp supported?(_model), do: false

  defp reference(%LLMDB.Model{provider: provider, id: id}), do: "#{provider}:#{id}"

  defp media_type(<<0x1A, 0x45, 0xDF, 0xA3, _rest::binary>>), do: {:ok, "audio/webm"}
  defp media_type(<<_size::32, "ftyp", _rest::binary>>), do: {:ok, "audio/mp4"}
  defp media_type(_bytes), do: {:error, :invalid_recording}
end
