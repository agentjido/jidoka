defmodule Jidoka.Inference.Transport do
  @moduledoc false

  @callback generate_text(term(), ReqLLM.Context.prompt(), keyword()) ::
              {:ok, ReqLLM.Response.t()} | {:error, term()}
  @callback stream_text(term(), ReqLLM.Context.prompt(), keyword()) ::
              {:ok, ReqLLM.StreamResponse.t()} | {:error, term()}
  @callback generate_object(term(), ReqLLM.Context.prompt(), term(), keyword()) ::
              {:ok, ReqLLM.Response.t()} | {:error, term()}
  @callback generate_image(term(), term(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback stream_image(term(), term(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback generate_video(term(), term(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback query_video(term(), String.t(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback wait_video(term(), String.t(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback retrieve_video_file(term(), String.t() | integer(), keyword()) ::
              {:ok, term()} | {:error, term()}
  @callback upload_video_file(term(), binary(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback stream_object(term(), ReqLLM.Context.prompt(), term(), keyword()) ::
              {:ok, ReqLLM.StreamResponse.t()} | {:error, term()}
  @callback embed(term(), String.t() | [String.t()], keyword()) ::
              {:ok, term()} | {:error, term()}
  @callback rerank(term(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback compact_context(term(), ReqLLM.Context.prompt(), keyword()) ::
              {:ok, term()} | {:error, term()}
  @callback evaluate(term(), term(), map(), keyword()) ::
              {:ok, ReqLLM.Response.t()} | {:error, term()}
  @callback evaluation_models() :: [String.t()]
  @callback ocr(term(), binary(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback ocr_file(term(), Path.t(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback transcribe(term(), term(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback transcribe_detailed(term(), term(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback speak(term(), String.t(), keyword()) :: {:ok, term()} | {:error, term()}
  @callback speak_detailed(term(), String.t(), keyword()) :: {:ok, term()} | {:error, term()}
end
