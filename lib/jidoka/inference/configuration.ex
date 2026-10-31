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
          {:ok, String.t()}
          | {:error,
             :model_not_configured
             | :invalid_model_role
             | :invalid_model
             | :settings_storage_error}
  def fetch(role, opts \\ []) do
    with {:ok, role} <- normalize_role(role) do
      fetch_model(role, opts)
    end
  end

  @spec put(String.t() | atom(), String.t(), keyword()) ::
          :ok | {:error, term()}
  def put(role, model, opts \\ [])

  def put(role, model, opts) when is_binary(model) do
    with {:ok, role} <- normalize_role(role),
         {:ok, model} <- canonical_model(model) do
      Settings.put(@prefix <> role, model, Keyword.take(opts, [:scope, :updated_by]))
    end
  end

  def put(_role, _model, _opts), do: {:error, :invalid_model}

  defp built_in_models do
    :jidoka
    |> Application.get_env(Jidoka.Inference, [])
    |> Keyword.get(:aliases, %{})
    |> Enum.reduce(%{}, fn
      {role, model}, configured when (is_atom(role) or is_binary(role)) and is_binary(model) ->
        case canonical_model(model) do
          {:ok, model} -> Map.put(configured, to_string(role), model)
          {:error, :invalid_model} -> configured
        end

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
          {@prefix <> role, model} when is_binary(model) ->
            case canonical_model(model) do
              {:ok, model} -> [{role, model}]
              {:error, :invalid_model} -> []
            end

          _other ->
            []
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

  @doc false
  @spec canonical_model(String.t()) :: {:ok, String.t()} | {:error, :invalid_model}
  def canonical_model(model) when is_binary(model) do
    case LLMDB.parse(String.trim(model)) do
      {:ok, reference} -> {:ok, LLMDB.format(reference)}
      {:error, _reason} -> {:error, :invalid_model}
    end
  end

  defp fetch_model(role, opts) do
    case Keyword.fetch(opts, :settings) do
      {:ok, values} when is_map(values) ->
        fetch_from_values(role, values)

      {:ok, _invalid} ->
        fetch_default(role)

      :error ->
        fetch_from_settings(role, opts)
    end
  end

  defp fetch_from_values(role, values) do
    case Map.fetch(values, @prefix <> role) do
      {:ok, model} when is_binary(model) -> canonical_model(model)
      _missing_or_invalid -> fetch_default(role)
    end
  end

  defp fetch_from_settings(role, opts) do
    defaults = built_in_models()

    resolve_opts =
      case Keyword.get(opts, :scope, :system) do
        {:user, user_id} -> [user_id: user_id]
        _system -> []
      end

    resolve_opts =
      case Map.fetch(defaults, role) do
        {:ok, default} -> Keyword.put(resolve_opts, :default, default)
        :error -> resolve_opts
      end

    case Settings.resolve(@prefix <> role, resolve_opts) do
      {:ok, model} when is_binary(model) -> canonical_model(model)
      {:ok, _invalid} -> {:error, :invalid_model}
      {:error, :setting_not_found} -> {:error, :model_not_configured}
      {:error, _reason} = error -> error
    end
  end

  defp fetch_default(role) do
    case Map.fetch(built_in_models(), role) do
      {:ok, model} -> {:ok, model}
      :error -> {:error, :model_not_configured}
    end
  end
end
