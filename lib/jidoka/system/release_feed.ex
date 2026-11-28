defmodule Jidoka.System.ReleaseFeed do
  @moduledoc false

  @max_body_bytes 256 * 1024
  @minimum_age 24 * 60 * 60
  @repository ~r/\A[A-Za-z0-9][A-Za-z0-9-]*\/[A-Za-z0-9_][A-Za-z0-9_.-]*\z/

  @doc "Checks the format of a release repository reference."
  def valid_repository?(repository),
    do: is_binary(repository) and Regex.match?(@repository, repository)

  @doc "Gets the architecture used for release selection."
  def architecture do
    case :erlang.system_info(:system_architecture) |> to_string() |> String.split("-") do
      ["aarch64" | _] -> "arm64"
      ["arm64" | _] -> "arm64"
      ["x86_64" | _] -> "x86_64"
      _ -> nil
    end
  end

  @doc "Fetches release information from the configured source."
  def fetch(repository, etag, now, request_options) do
    headers = [{"accept", "application/vnd.github+json"}]
    headers = if etag, do: [{"if-none-match", etag} | headers], else: headers

    request_options
    |> Req.new()
    |> Req.get(
      url: "https://api.github.com/repos/#{repository}/releases/latest",
      headers: headers,
      redirect: false,
      retry: false,
      compressed: false,
      decode_body: false,
      receive_timeout: 5_000,
      into: &collect_body/2
    )
    |> response(now)
  end

  @doc "Lists releases that match the upgrade criteria."
  def eligible(release, installed, repository, architecture, now) do
    with %{
           "draft" => false,
           "prerelease" => false,
           "tag_name" => "v" <> version,
           "published_at" => published_at,
           "assets" => assets
         }
         when is_binary(published_at) and is_list(assets) <- release,
         {:ok, %Version{pre: []} = parsed} <- Version.parse(version),
         {:ok, published, _offset} <- DateTime.from_iso8601(published_at),
         age when age >= 0 <- now - DateTime.to_unix(published) do
      expected = "Jidoka-#{version}-macos-#{architecture}.dmg"

      cond do
        Version.compare(installed, parsed) != :lt ->
          :current

        not Enum.any?(assets, &match?(%{"name" => ^expected, "state" => "uploaded"}, &1)) ->
          :unavailable

        age < @minimum_age ->
          :pending

        true ->
          tag = URI.encode("v" <> version, &URI.char_unreserved?/1)

          {:available,
           %{version: version, url: "https://github.com/#{repository}/releases/tag/#{tag}"}}
      end
    else
      _ -> :unavailable
    end
  end

  defp collect_body({:data, data}, {request, response}) do
    if byte_size(response.body) + byte_size(data) <= @max_body_bytes do
      {:cont, {request, %{response | body: response.body <> data}}}
    else
      {:halt, {request, %{response | body: :too_large}}}
    end
  end

  defp response({:ok, %{status: 200, body: body} = response}, _now)
       when is_binary(body) and byte_size(body) <= @max_body_bytes do
    case JSON.decode(body) do
      {:ok, release} when is_map(release) -> {:ok, release, header(response, "etag")}
      _ -> {:error, :invalid_response}
    end
  end

  defp response({:ok, %{status: 200}}, _now), do: {:error, :invalid_response}
  defp response({:ok, %{status: 304}}, _now), do: :not_modified
  defp response({:ok, %{status: 404}}, _now), do: :missing

  defp response({:ok, %{status: status} = response}, now) when status in [403, 429] do
    retry_after = integer_header(response, "retry-after")
    reset = integer_header(response, "x-ratelimit-reset")

    if status == 429 or not is_nil(retry_after) or
         header(response, "x-ratelimit-remaining") == "0" do
      {:rate_limited, max(now + (retry_after || 0), reset || now)}
    else
      {:error, :http_error}
    end
  end

  defp response({:ok, _response}, _now), do: {:error, :http_error}
  defp response({:error, _reason}, _now), do: {:error, :request_failed}

  defp header(response, key), do: List.first(Req.Response.get_header(response, key))

  defp integer_header(response, key) do
    with value when is_binary(value) <- header(response, key),
         {number, ""} when number >= 0 <- Integer.parse(value) do
      number
    else
      _ -> nil
    end
  end
end
