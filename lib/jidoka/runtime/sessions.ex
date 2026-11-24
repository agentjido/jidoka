defmodule Jidoka.Runtime.Sessions do
  @moduledoc "Reads stored Sessions and their ordered Messages."

  alias Jidoka.Runtime.Sessions.{Store, ThreadCodec}

  @allowed_list_options [:limit, :offset]
  @type session_view :: map()

  @doc "Lists one bounded page of an Agent's durable Sessions."
  @spec list(String.t(), keyword()) :: {:ok, [session_view()]} | {:error, term()}
  def list(agent_id, opts \\ []) do
    with {:ok, opts} <- list_options(opts), do: Store.list(agent_id, opts)
  end

  @doc "Lists one bounded page of Session summaries without Messages."
  @spec list_summaries(String.t(), keyword()) :: {:ok, [session_view()]} | {:error, term()}
  def list_summaries(agent_id, opts \\ []) do
    with {:ok, opts} <- list_options(opts), do: Store.list_summaries(agent_id, opts)
  end

  @doc "Returns one durable Session and its ordered Messages."
  @spec get(String.t()) :: {:ok, session_view()} | {:error, term()}
  def get(session_id), do: Store.get(session_id)

  @doc "Returns the visible text from a Session message payload."
  @spec visible_text(term()) :: String.t()
  defdelegate visible_text(payload), to: ThreadCodec

  defp list_options(opts) when is_list(opts) do
    if Keyword.keyword?(opts) and Keyword.keys(opts) -- @allowed_list_options == [],
      do: {:ok, opts},
      else: {:error, :invalid_session_options}
  end

  defp list_options(_opts), do: {:error, :invalid_session_options}
end
