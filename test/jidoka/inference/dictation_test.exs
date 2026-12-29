defmodule Jidoka.Inference.DictationTest do
  # Tests set provider keys in the OS environment, which other inference
  # modules read, so this module cannot run concurrently with them.
  use ExUnit.Case, async: false
  use Mimic

  @moduletag :unit

  alias Jidoka.Inference.Usage.Request
  alias Jidoka.Settings

  @model "openai:whisper-1"
  @scribe "elevenlabs:scribe_v2"
  @webm <<0x1A, 0x45, 0xDF, 0xA3, 0, 1>>
  @mp4 <<0, 0, 0, 20, "ftyp", "M4A ">>

  test "rejects empty recordings and recordings above the published limits" do
    %{bytes: max_bytes, duration_ms: max_duration} = Jidoka.dictation_limits()

    for {bytes, duration} <- [
          {"", 1},
          {@webm, 0},
          {@webm, max_duration + 1},
          {@webm, 1.0},
          {:binary.copy(<<0>>, max_bytes + 1), 1}
        ] do
      assert {:error, :invalid_recording} = Jidoka.transcribe_dictation(@model, bytes, duration)
    end
  end

  test "rejects transcription when the model is missing or has changed" do
    expect(Settings, :get, fn "dictation.model" -> {:error, :setting_not_found} end)
    assert {:error, :not_configured} = Jidoka.transcribe_dictation(@model, @webm, 1)

    configured_model(1)

    assert {:error, :configuration_changed} =
             Jidoka.transcribe_dictation("openai:gpt-4o-transcribe", @webm, 1)
  end

  test "a configured model rejects an unsupported container" do
    configured_model(1)
    assert {:error, :invalid_recording} = Jidoka.transcribe_dictation(@model, "plain text", 1)
  end

  test "passes the detected MIME type and returns a trimmed transcript" do
    configured_model(2)

    for {bytes, mime} <- [{@webm, "audio/webm"}, {@mp4, "audio/mp4"}] do
      expect(ReqLLM, :transcribe, fn @model, {:binary, ^bytes, ^mime}, opts ->
        assert opts[:total_timeout] == 30_000
        assert opts[:max_retries] == 0
        {:ok, %{text: "  Dictated words  "}}
      end)

      expect_usage(:ok)
      assert {:ok, "Dictated words"} = Jidoka.transcribe_dictation(@model, bytes, 1)
    end
  end

  test "distinguishes silence from a provider failure" do
    configured_model(2)

    expect(ReqLLM, :transcribe, fn @model, {:binary, @webm, "audio/webm"}, _opts ->
      {:ok, %{text: "   "}}
    end)

    expect_usage(:ok)
    assert {:error, :no_speech} = Jidoka.transcribe_dictation(@model, @webm, 1)

    expect(ReqLLM, :transcribe, fn @model, {:binary, @webm, "audio/webm"}, _opts ->
      {:error, :provider_unavailable}
    end)

    expect_usage(:error)
    assert {:error, :transcription_failed} = Jidoka.transcribe_dictation(@model, @webm, 1)
  end

  test "rejects non-transcription models and clears a blank selection" do
    assert {:error, :unsupported_model} = Jidoka.configure_dictation("openai:gpt-5-mini")
    assert {:error, :unsupported_model} = Jidoka.configure_dictation(nil)

    expect(Settings, :delete, fn "dictation.model" -> :ok end)
    assert :ok = Jidoka.configure_dictation("")
  end

  test "lists only available transcription models and saves the selected canonical model" do
    with_provider_keys()
    expect(Ash, :read, fn Jidoka.Inference.Credentials.ProviderCredential, _opts -> {:ok, []} end)
    expect(Settings, :put, fn "dictation.model", @scribe -> :ok end)
    expect(Settings, :get, fn "dictation.model" -> {:ok, @scribe} end)

    choices = Jidoka.dictation_options()
    assert {"ElevenLabs · Scribe v2", @scribe} in choices
    assert Enum.any?(choices, fn {_label, model} -> model == @model end)
    refute Enum.any?(choices, fn {_label, model} -> model == "openai:gpt-5-mini" end)
    assert :ok = Jidoka.configure_dictation(@scribe)
    assert %{model: @scribe, provider: "ElevenLabs"} = Jidoka.dictation_model()
  end

  defp with_provider_keys do
    vars = ["OPENAI_API_KEY", "ELEVENLABS_API_KEY"]
    previous = Map.new(vars, &{&1, System.get_env(&1)})
    Enum.each(vars, &System.put_env(&1, "dictation-fixture"))

    on_exit(fn ->
      Enum.each(previous, fn
        {var, nil} -> System.delete_env(var)
        {var, value} -> System.put_env(var, value)
      end)
    end)
  end

  defp configured_model(reads) do
    previous = System.get_env("OPENAI_API_KEY")
    System.put_env("OPENAI_API_KEY", "dictation-fixture")

    on_exit(fn ->
      if previous,
        do: System.put_env("OPENAI_API_KEY", previous),
        else: System.delete_env("OPENAI_API_KEY")
    end)

    expect(Settings, :get, reads, fn "dictation.model" -> {:ok, @model} end)
  end

  defp expect_usage(status) do
    expect(Ash, :create, fn Request, attrs, opts ->
      assert %{operation: "transcribe", model: @model, status: ^status} = attrs
      assert opts[:action] == :record
      refute Map.has_key?(attrs, :text)
      refute Map.has_key?(attrs, :audio)
      {:ok, %Request{}}
    end)
  end
end
