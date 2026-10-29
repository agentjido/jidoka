defmodule Jidoka.Inference.Configuration do
  @moduledoc false

  alias Jidoka.Settings

  @prefix "models."

  @spec models(keyword()) :: %{optional(String.t()) => String.t()}
  def models(opts \\ []) do
    built_in_models()
    |> Map.merge(setting_models(opts))
  end

  @spec fetch(String.t() | atom(), keyword()) ::
          {:ok, String.t()} | {:error, :model_not_configured | :invalid_model_role}
  def fetch(role, opts \\ []) do
    with {:ok, role} <- normalize_role(role),
         {:ok, model} <- Map.fetch(models(opts), role) do
      {:ok, model}
    else
      :error -> {:error, :model_not_configured}
      {:error, _reason} = error -> error
    end
  end

  @spec put(String.t() | atom(), String.t(), keyword()) ::
          :ok | {:error, term()}
  def put(role, model, opts \\ [])

  def put(role, model, opts) when is_binary(model) do
    with {:ok, role} <- normalize_role(role) do
      Settings.put(@prefix <> role, model, Keyword.take(opts, [:scope, :updated_by]))
    end
  end

  def put(_role, _model, _opts), do: {:error, :invalid_model}

  defp built_in_models do
    :jido_ai
    |> Application.get_env(:model_aliases, %{})
    |> Enum.reduce(%{}, fn
      {role, model}, configured when (is_atom(role) or is_binary(role)) and is_binary(model) ->
        Map.put(configured, to_string(role), model)

      _invalid, configured ->
        configured
    end)
  end

  defp setting_models(opts) do
    values =
      case Keyword.fetch(opts, :settings) do
        {:ok, values} when is_map(values) -> {:ok, values}
        {:ok, _invalid} -> {:error, :invalid_settings}
        :error -> Settings.list(Keyword.take(opts, [:scope]))
      end

    case values do
      {:ok, values} ->
        values
        |> Enum.flat_map(fn
          {@prefix <> role, model} when is_binary(model) -> [{role, model}]
          _other -> []
        end)
        |> Map.new()

      {:error, _reason} ->
        %{}
    end
  end

  defp normalize_role(role) when is_atom(role) and not is_nil(role),
    do: role |> Atom.to_string() |> normalize_role()

  defp normalize_role(role) when is_binary(role) do
    role = String.trim(role)

    if role != "" and byte_size(role) <= 100 and Regex.match?(~r/^[a-z][a-z0-9_-]*$/, role),
      do: {:ok, role},
      else: {:error, :invalid_model_role}
  end

  defp normalize_role(_role), do: {:error, :invalid_model_role}
end
