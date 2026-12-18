defmodule JidokaWeb.Mount do
  @moduledoc false

  @doc false
  def prefix(%Plug.Conn{private: %{jidoka_prefix: prefix}}), do: prefix

  def prefix(%Plug.Conn{} = conn) do
    script = Enum.map_join(conn.script_name, "", &("/" <> &1))
    script <> (conn.private[:jidoka_mount] || "")
  end

  def prefix(%{assigns: assigns}), do: prefix(assigns)
  def prefix(%{jidoka_prefix: prefix}), do: prefix
  def prefix(_context), do: ""

  @doc false
  def path(context, path) do
    case prefix(context) do
      "" -> path
      prefix when path == "/" -> prefix
      prefix -> prefix <> path
    end
  end
end
