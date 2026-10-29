defmodule Jidoka.Inference.Scanner do
  @moduledoc false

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
end
