defmodule Jidoka.Inference.Client do
  @moduledoc false

  @spec generate_text(ReqLLM.generation_model_input(), ReqLLM.Context.prompt(), keyword()) ::
          {:ok, ReqLLM.Response.t()} | {:error, term()}
  def generate_text(model, messages, opts \\ []), do: ReqLLM.generate_text(model, messages, opts)

  defdelegate stream_text(model, messages, opts \\ []), to: ReqLLM
  defdelegate generate_object(model, messages, schema, opts \\ []), to: ReqLLM
  defdelegate embed(model, input, opts \\ []), to: ReqLLM
end
