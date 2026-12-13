defmodule Jidoka.Inference.Usage do
  @moduledoc false

  require Logger
  import Ecto.Query, only: [from: 2]

  alias Jidoka.Inference.Usage.{Domain, Request}

  @usage_fields [
    :input_tokens,
    :output_tokens,
    :total_tokens,
    :cache_read_tokens,
    :cache_write_tokens,
    :reasoning_tokens,
    :total_cost
  ]
  @record_fields [
                   :id,
                   :operation,
                   :provider,
                   :model,
                   :connection_id,
                   :connection_version,
                   :status,
                   :duration_us,
                   :inserted_at
                 ] ++
                   @usage_fields

  @doc "Lists the most recent usage records."
  def list(limit) when is_integer(limit) and limit in 1..250 do
    query =
      Request
      |> Ash.Query.sort(inserted_at: :desc, id: :desc)
      |> Ash.Query.limit(limit)

    case Ash.read(query, domain: Domain, authorize?: false) do
      {:ok, records} -> {:ok, Enum.map(records, &Map.take(&1, @record_fields))}
      {:error, _reason} -> {:error, :usage_storage_error}
    end
  end

  def list(_limit), do: {:error, :invalid_limit}

  @doc "Aggregates all recorded inference requests inside the selected window."
  def trends(since, until) do
    query =
      from request in "jidoka_inference_usage",
        where: request.inserted_at >= ^since and request.inserted_at <= ^until,
        group_by: [request.provider, request.model],
        order_by: [desc: count(), asc: request.provider, asc: request.model],
        limit: 101,
        select: %{
          provider: request.provider,
          model: request.model,
          requests: count(),
          errors: sum(fragment("CASE WHEN ? = 'error' THEN 1 ELSE 0 END", request.status)),
          cancelled: sum(fragment("CASE WHEN ? = 'cancelled' THEN 1 ELSE 0 END", request.status)),
          tokens: sum(request.total_tokens),
          measured_tokens: count(request.total_tokens),
          average_us: avg(request.duration_us),
          max_us: max(request.duration_us)
        }

    {:ok, Jidoka.Storage.repo().all(query)}
  rescue
    _error in [Ecto.QueryError, DBConnection.ConnectionError, Postgrex.Error, Sediment.Error] ->
      {:error, :usage_storage_error}
  end

  @doc "Runs a request and records its result."
  def observe(operation, model, request, ref \\ nil) do
    started_at = System.monotonic_time()
    result = request.()
    complete_result(Ecto.UUID.generate(), operation, model, result, started_at, ref)
    result
  end

  @doc "Records usage from an inference result."
  def complete_result(id, operation, model, result, started_at, ref \\ nil) do
    duration = System.monotonic_time() - started_at

    case result do
      {:ok, %{call_metadata: metadata}} when is_map(metadata) ->
        identity = resolved_identity(metadata) || model
        complete(id, operation, identity, :ok, metadata[:usage], duration, ref)

      {:ok, %{usage: usage} = response} ->
        complete(id, operation, resolved_identity(response) || model, :ok, usage, duration, ref)

      {:ok, _value} ->
        complete(id, operation, model, :ok, nil, duration, ref)

      _error ->
        complete(id, operation, model, :error, nil, duration, ref)
    end
  end

  @doc "Records telemetry and usage for a completed request."
  def complete(id, operation, model, status, usage, duration, ref \\ nil) do
    {model, provider} = model_metadata(model)
    usage = normalize_usage(usage)
    metadata = %{operation: operation, model: model, provider: provider, status: status}

    :telemetry.execute(
      [:jidoka, :inference, :request, :stop],
      Map.put(usage, :duration, duration),
      metadata
    )

    attrs =
      usage
      |> Map.merge(%{
        id: id,
        operation: Atom.to_string(operation),
        provider: provider && Atom.to_string(provider),
        model: provider && model,
        status: status,
        duration_us: System.convert_time_unit(duration, :native, :microsecond)
      })

    case ref do
      nil ->
        persist(attrs)

      {name, version} ->
        persist(Map.merge(attrs, %{connection_id: name, connection_version: version}))
    end
  end

  defp persist(attrs) do
    case Ash.create(Request, attrs,
           action: :record,
           domain: Domain,
           authorize?: false,
           timeout: 1_000
         ) do
      {:ok, _record} -> :ok
      {:error, _reason} -> warn_write_failed()
    end
  rescue
    _error -> warn_write_failed()
  catch
    :exit, _reason -> warn_write_failed()
  end

  defp warn_write_failed do
    Logger.warning("Could not record inference usage")
  end

  defp normalize_usage(usage) when is_map(usage) and map_size(usage) > 0 do
    normalized = usage |> ReqLLM.Usage.normalize() |> Map.take(@usage_fields)

    case Map.get(usage, :total_cost, Map.get(usage, "total_cost")) do
      cost when is_number(cost) and cost >= 0 -> Map.put(normalized, :total_cost, cost)
      _other -> normalized
    end
  end

  defp normalize_usage(_usage), do: %{}

  defp resolved_identity(%{provider: provider, model: model})
       when is_atom(provider) and not is_nil(provider) and is_binary(model),
       do: {provider, model}

  defp resolved_identity(%ReqLLM.Response{model: model}) when is_binary(model) do
    case LLMDB.parse(model) do
      {:ok, reference} -> reference
      {:error, _reason} -> nil
    end
  end

  defp resolved_identity(_response), do: nil

  defp model_metadata(model) when is_binary(model) do
    case LLMDB.parse(model) do
      {:ok, {provider, _model_id} = reference} -> {LLMDB.format(reference), provider}
      {:error, _reason} -> {model, nil}
    end
  end

  defp model_metadata({provider, model_id})
       when is_atom(provider) and not is_nil(provider) and is_binary(model_id),
       do: {LLMDB.format({provider, model_id}), provider}

  defp model_metadata({provider, model_id}) when is_binary(provider) and is_binary(model_id),
    do: model_metadata(provider <> ":" <> model_id)

  defp model_metadata({provider, fields}) when is_list(fields),
    do: model_metadata({provider, fields[:id] || fields[:model]})

  defp model_metadata({provider, model_id, opts}) when is_list(opts),
    do: model_metadata({provider, model_id})

  defp model_metadata(%LLMDB.Model{provider: provider, id: model_id}),
    do: model_metadata({provider, model_id})

  defp model_metadata(%{} = spec) when not is_struct(spec) do
    provider = spec[:provider] || spec["provider"]
    model = spec[:id] || spec["id"] || spec[:model] || spec["model"]
    model_metadata({provider, model})
  end

  defp model_metadata(_model), do: {nil, nil}
end
