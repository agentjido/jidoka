defmodule Jidoka.Data.Target do
  @moduledoc "Validates runtime deployment settings against the compiled storage target."

  @target Jidoka.Data.target()
  @target_string Atom.to_string(@target)

  @spec validate_runtime_target(String.t() | nil) :: :ok | no_return()
  def validate_runtime_target(runtime_target \\ System.get_env("JIDOKA_TARGET"))

  def validate_runtime_target(nil), do: :ok

  def validate_runtime_target(@target_string), do: :ok

  def validate_runtime_target(runtime_target) do
    raise ArgumentError,
          "JIDOKA_TARGET=#{inspect(runtime_target)} does not match compiled target #{@target}"
  end
end
