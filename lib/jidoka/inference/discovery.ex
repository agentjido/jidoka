defmodule Jidoka.Inference.Discovery do
  @moduledoc false

  @local_model_servers [
    %{id: :ollama, name: "Ollama", endpoint: "http://127.0.0.1:11434"},
    %{id: :lmstudio, name: "LM Studio", endpoint: "http://127.0.0.1:1234"}
  ]

  @spec local_model_servers() :: [map()]
  def local_model_servers, do: @local_model_servers

  @spec scan() :: Jidoka.Inference.Scanner.scan()
  def scan, do: scanner().scan()

  defp scanner do
    Application.get_env(:jidoka, :inference_scanner, Jidoka.Inference.Detector)
  end
end
