defmodule Jidoka.Analytics.Schema do
  @moduledoc "Defines and validates the product events that Jidoka can report."

  @type validator :: :boolean | :non_neg_integer | :semver | {:enum, [atom()]}
  @type property_name :: atom() | String.t()
  @type validation_error ::
          :invalid_properties
          | :prohibited_properties
          | :unknown_event
          | :unknown_properties
          | {:invalid_property, property_name()}
          | {:missing_properties, [atom()]}

  @schemas %{
    application_started: %{
      version: 1,
      required: [:target],
      properties: %{
        target: {:enum, [:desktop, :server]},
        app_version: :semver
      }
    },
    onboarding_completed: %{
      version: 1,
      required: [:connection_source],
      properties: %{
        connection_source: {:enum, [:environment, :stored, :local]},
        owner_registered?: :boolean,
        elapsed_ms: :non_neg_integer
      }
    },
    agent_created: %{
      version: 1,
      required: [:source],
      properties: %{
        source: {:enum, [:onboarding, :library, :import, :api]},
        enabled?: :boolean
      }
    },
    ai_request_completed: %{
      version: 1,
      required: [:outcome],
      properties: %{
        outcome: {:enum, [:ok, :cancelled, :timeout, :error]},
        duration_ms: :non_neg_integer,
        tool_count: :non_neg_integer
      }
    }
  }

  @prohibited_markers [
    "prompt",
    "response",
    "api_key",
    "credential",
    "secret",
    "email",
    "agent_definition",
    "agent_document",
    "file_path",
    "filesystem_path",
    "working_directory",
    "raw_error",
    "exception",
    "stacktrace",
    "error_message"
  ]

  @spec events() :: [atom()]
  def events, do: @schemas |> Map.keys() |> Enum.sort()

  @spec fetch(atom()) :: {:ok, map()} | {:error, :unknown_event}
  def fetch(name) when is_atom(name) do
    case Map.fetch(@schemas, name) do
      {:ok, schema} -> {:ok, schema}
      :error -> {:error, :unknown_event}
    end
  end

  def fetch(_name), do: {:error, :unknown_event}

  @spec validate(atom(), map()) :: {:ok, pos_integer(), map()} | {:error, validation_error()}
  def validate(name, properties) when is_map(properties) do
    with {:ok, schema} <- fetch(name),
         :ok <- reject_prohibited_properties(properties),
         :ok <- reject_unknown_properties(properties, schema),
         :ok <- require_properties(properties, schema),
         :ok <- validate_properties(properties, schema) do
      {:ok, schema.version, properties}
    end
  end

  def validate(name, _properties) do
    with {:ok, _schema} <- fetch(name) do
      {:error, :invalid_properties}
    end
  end

  defp reject_prohibited_properties(properties) do
    case Enum.find(Map.keys(properties), &prohibited_property?/1) do
      nil -> :ok
      _property -> {:error, :prohibited_properties}
    end
  end

  defp reject_unknown_properties(properties, schema) do
    allowed = schema.properties |> Map.keys() |> MapSet.new()

    unknown =
      properties
      |> Map.keys()
      |> Enum.reject(&MapSet.member?(allowed, &1))
      |> Enum.sort_by(&inspect/1)

    if unknown == [], do: :ok, else: {:error, :unknown_properties}
  end

  defp require_properties(properties, schema) do
    missing = Enum.reject(schema.required, &Map.has_key?(properties, &1))
    if missing == [], do: :ok, else: {:error, {:missing_properties, missing}}
  end

  defp validate_properties(properties, schema) do
    Enum.reduce_while(properties, :ok, fn {property, value}, :ok ->
      validator = Map.fetch!(schema.properties, property)

      if valid_value?(validator, value) do
        {:cont, :ok}
      else
        {:halt, {:error, {:invalid_property, property}}}
      end
    end)
  end

  defp valid_value?(:boolean, value), do: is_boolean(value)
  defp valid_value?(:non_neg_integer, value), do: is_integer(value) and value >= 0

  defp valid_value?(:semver, value) when is_binary(value) do
    String.match?(value, ~r/\A\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?\z/)
  end

  defp valid_value?(:semver, _value), do: false
  defp valid_value?({:enum, values}, value), do: value in values

  defp prohibited_property?(property) when is_atom(property) do
    property
    |> Atom.to_string()
    |> prohibited_name?()
  end

  defp prohibited_property?(property) when is_binary(property), do: prohibited_name?(property)
  defp prohibited_property?(_property), do: false

  defp prohibited_name?(name) do
    normalized =
      name
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "_")
      |> String.trim("_")

    Enum.any?(@prohibited_markers, &String.contains?(normalized, &1)) or
      normalized in ["error", "errors", "reason", "path", "paths", "definition"]
  end
end
