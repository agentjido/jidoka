defmodule JidokaTest.Actions.SessionReply do
  @moduledoc false

  use Jido.Action,
    name: "session_reply",
    description: "Returns the user messages received by a non-AI Session.",
    schema: Zoi.object(%{input: Zoi.string()}),
    output_schema: Zoi.object(%{output: Zoi.string()})

  alias Jido.{Session, Thread}

  @impl true
  def run(%{input: input}, %{jidoka_session: document}) do
    with {:ok, session} <- Session.decode(document) do
      previous =
        for %{payload: %{"role" => "user", "text" => text}} <-
              Thread.filter_by_kind(session.thread, :message),
            do: text

      {:ok, %{output: "Saw: " <> Enum.join(previous ++ [input], " | ")}}
    end
  end

  def run(%{input: input}, _context), do: {:ok, %{output: "Saw: " <> input}}
end
