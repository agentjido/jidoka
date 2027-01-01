defmodule Jidoka.Agents.Builder.Rules do
  @moduledoc """
  Rules that narrow what a Builder instance may change or run.

  A rule is data: a name, an answer and what it matches. Supply the rules
  in the instance state with the Realm:

      state: %{
        workspace: %{
          realm_id: realm_id,
          rules: [
            %{name: "source", answer: "allow", path: "lib/**"},
            %{name: "tests", answer: "allow", path: "test/**"},
            %{name: "elsewhere", answer: "deny", tool: "edit"}
          ]
        }
      }

  The built-in rules are read first and an instance cannot override them.
  Then the instance rules are read in order and the first match answers. A
  call that no rule matches is allowed.

  Rules apply to the tools that change files or run commands. The Realm's
  grants decide what a Builder can read. An allowed call is not approved:
  a tool that needs review still waits for a person.
  """

  alias Jido.Joi

  @tools ~w(write edit bash run_check)
  @builtin [%{name: "git-internals", answer: "deny", path: ".git/**"}]

  @type rule :: %{
          required(:name) => String.t(),
          required(:answer) => String.t(),
          optional(:tool) => String.t(),
          optional(:path) => String.t()
        }

  @doc "Returns the schema of the rules in the instance state."
  def schema do
    text = Joi.string() |> Joi.min(1) |> Joi.max(255)

    Joi.list(
      Joi.object(
        %{
          name: text,
          answer: Joi.enum(["allow", "deny"]),
          tool: Joi.enum(@tools) |> Joi.optional(),
          path: text |> Joi.optional()
        },
        unrecognized_keys: :error
      )
    )
    |> Joi.max(64)
    |> Joi.default([])
  end

  @doc "Returns the rules that apply to every instance."
  def builtin, do: @builtin

  @doc "Answers one call. A denial names the rule that refused it."
  @spec check([rule()], String.t(), String.t() | nil) ::
          :ok | {:error, {:denied_by_rule, String.t()}}
  def check(rules, tool, path) when tool in @tools do
    request = %{tool: tool, path: normalize(path)}

    case Enum.find(@builtin ++ rules, &matches?(&1, request)) do
      %{answer: "deny", name: name} -> {:error, {:denied_by_rule, name}}
      _allowed -> :ok
    end
  end

  def check(_rules, _tool, _path), do: :ok

  defp matches?(rule, request) do
    tool?(rule, request.tool) and path?(rule, request.path)
  end

  defp tool?(%{tool: tool}, requested), do: tool == requested
  defp tool?(_rule, _requested), do: true

  # A rule with a path never matches a call that has none, such as a command.
  defp path?(%{path: _pattern}, nil), do: false
  defp path?(%{path: pattern}, path), do: Regex.match?(pattern(pattern), path)
  defp path?(_rule, _path), do: true

  defp normalize(nil), do: nil
  defp normalize("./" <> path), do: normalize(path)
  defp normalize(path), do: path

  defp pattern(glob) do
    glob
    |> Regex.escape()
    |> String.replace("\\*\\*/", "(?:.*/)?")
    |> String.replace("\\*\\*", ".*")
    |> String.replace("\\*", "[^/]*")
    |> String.replace("\\?", "[^/]")
    |> then(&Regex.compile!("^" <> &1 <> "$", "u"))
  end
end
