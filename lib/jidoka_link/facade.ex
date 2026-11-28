defmodule JidokaLink.Facade do
  @moduledoc false

  @doc "Defines a facade function that dispatches the selected Link operation."
  defmacro defsignal(head, arguments) do
    quote do
      def unquote(head), do: call_facade(unquote_splicing(arguments))
    end
  end
end
