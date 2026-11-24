defmodule JidokaLink.Facade do
  @moduledoc false

  defmacro defsignal(head, arguments) do
    quote do
      def unquote(head), do: call_facade(unquote_splicing(arguments))
    end
  end
end
