defmodule Jidoka.Chat.NativeConfig do
  @moduledoc false

  # The room and runtime register each other by name. These options carry
  # callback modules. Neither DSL calls those modules during compilation.
  defmacro runtime_options(options) do
    Macro.expand_literals(options, %{__CALLER__ | function: {:room_definitions, 0}})
  end

  defmacro room_runtime(module) do
    Macro.expand_literals(module, %{__CALLER__ | function: {:definition, 0}})
  end
end
