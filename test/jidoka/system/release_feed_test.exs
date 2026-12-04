defmodule Jidoka.System.ReleaseFeedTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jidoka.System.ReleaseFeed

  @published ~U[2026-11-24 12:00:00Z]
  @now DateTime.to_unix(@published) + 86_400

  test "accepts a newer stable version with the matching uploaded asset" do
    assert {:available, %{version: "1.10.0"}} = eligible(release(), "1.9.0")
    assert :current = eligible(release(), "1.10.0")
    assert :current = eligible(release(), "2.0.0")
  end

  test "ignores draft, prerelease, invalid tags and dates, and unavailable assets" do
    release = release()

    for fields <- [
          %{"draft" => true},
          %{"prerelease" => true},
          %{"tag_name" => "v1.10.0-rc.1"},
          %{"tag_name" => "1.10.0"},
          %{"tag_name" => "vbanana"},
          %{"published_at" => "invalid"},
          %{"published_at" => "2026-11-26T12:00:00Z"},
          %{"assets" => []},
          %{"assets" => [%{"name" => "Jidoka-1.10.0-macos-x86_64.dmg", "state" => "uploaded"}]},
          %{"assets" => [%{"name" => "Jidoka-1.10.0-macos-arm64.dmg", "state" => "new"}]}
        ] do
      assert :unavailable = eligible(Map.merge(release, fields), "1.9.0")
    end
  end

  test "rejects malformed or oversized data and redirect responses" do
    for {status, body, expected} <- [
          {200, "broken JSON", :invalid_response},
          {200, String.duplicate(" ", 256 * 1024 + 1), :invalid_response},
          {302, "", :http_error}
        ] do
      Req.Test.stub(__MODULE__, fn conn ->
        conn
        |> Plug.Conn.put_resp_header("location", "https://example.test/elsewhere")
        |> Plug.Conn.send_resp(status, body)
      end)

      assert {:error, ^expected} =
               ReleaseFeed.fetch("jidoka-fixture/releases", nil, @now,
                 plug: {Req.Test, __MODULE__}
               )
    end
  end

  test "uses the reset time only when GitHub reports a rate limit" do
    Req.Test.stub(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("x-ratelimit-remaining", "0")
      |> Plug.Conn.put_resp_header("x-ratelimit-reset", Integer.to_string(@now + 7_200))
      |> Plug.Conn.send_resp(403, "")
    end)

    assert {:rate_limited, deadline} =
             ReleaseFeed.fetch("jidoka-fixture/releases", nil, @now, plug: {Req.Test, __MODULE__})

    assert deadline == @now + 7_200
  end

  defp eligible(release, version) do
    ReleaseFeed.eligible(
      release,
      Version.parse!(version),
      "jidoka-fixture/releases",
      "arm64",
      @now
    )
  end

  defp release do
    %{
      "tag_name" => "v1.10.0",
      "published_at" => DateTime.to_iso8601(@published),
      "draft" => false,
      "prerelease" => false,
      "assets" => [%{"name" => "Jidoka-1.10.0-macos-arm64.dmg", "state" => "uploaded"}]
    }
  end
end
