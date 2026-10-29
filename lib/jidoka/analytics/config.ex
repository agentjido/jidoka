defmodule Jidoka.Analytics.Config do
  @moduledoc false

  @file_name "installation_id"

  @spec reporter(module()) :: module()
  def reporter(default), do: Keyword.get(config(), :reporter, default)

  @spec consent_default?() :: boolean()
  def consent_default?, do: Keyword.get(config(), :consent, :denied) == :granted

  @spec installation_identity_path() ::
          {:ok, Path.t()} | {:error, :installation_identity_unavailable}
  def installation_identity_path do
    case Keyword.get(config(), :installation_identity_path) do
      path when is_binary(path) ->
        {:ok, path}

      _other ->
        case Application.fetch_env(:jidoka, :data_root) do
          {:ok, data_root} when is_binary(data_root) ->
            {:ok, Path.join([data_root, "analytics", @file_name])}

          _error ->
            {:error, :installation_identity_unavailable}
        end
    end
  end

  defp config do
    case Application.get_env(:jidoka, :analytics, []) do
      config when is_list(config) -> config
      _invalid -> []
    end
  end
end
