defmodule Jidoka.AIConnections do
  @moduledoc "Discovery for local LLM servers and coding-agent CLI harnesses."

  @local_model_servers [
    %{id: :ollama, name: "Ollama", endpoint: "http://127.0.0.1:11434"},
    %{id: :lmstudio, name: "LM Studio", endpoint: "http://127.0.0.1:1234"}
  ]

  @type harness :: %{
          required(:id) => atom(),
          required(:name) => String.t(),
          required(:installed) => boolean(),
          required(:ready) => boolean(),
          required(:authenticated) => boolean() | :unknown,
          optional(:version) => String.t() | nil
        }

  @type local_llm :: %{
          required(:id) => atom(),
          required(:name) => String.t(),
          required(:ready) => boolean(),
          required(:models) => [String.t()]
        }

  @type scan :: %{required(:harnesses) => [harness()], required(:local_llms) => [local_llm()]}

  @callback scan() :: scan()

  @doc "Lists local model servers that Jidoka can detect."
  @spec local_model_servers() :: [map()]
  def local_model_servers, do: @local_model_servers

  @spec scan() :: scan()
  def scan do
    detector().scan()
  end

  @spec usable?(scan()) :: boolean()
  def usable?(%{harnesses: harnesses, local_llms: local_llms}) do
    Enum.any?(harnesses, & &1.ready) or Enum.any?(local_llms, & &1.ready)
  end

  defp detector do
    Application.get_env(:jidoka, :ai_connection_detector, Jidoka.AIConnections.Detector)
  end
end
