defmodule Jidoka.RuntimeConfigTest do
  use ExUnit.Case, async: true

  test "the compiled artifact exposes one matching release name" do
    expected_release =
      Map.fetch!(
        %{server: :jidoka_server, desktop: :jidoka_desktop},
        Jidoka.Storage.Profile.target()
      )

    assert Jidoka.Storage.Profile.release() == expected_release
  end
end
