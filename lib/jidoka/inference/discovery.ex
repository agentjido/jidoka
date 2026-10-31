defmodule Jidoka.Inference.Discovery do
  @moduledoc false

  @spec local_model_servers() :: [map()]
  def local_model_servers, do: Jidoka.Inference.LocalServers.public()

  @spec scan() :: Jidoka.Inference.Scanner.scan()
  def scan, do: scanner().scan()

  defp scanner do
    Application.get_env(:jidoka, :inference_scanner, Jidoka.Inference.Detector)
  end
end
