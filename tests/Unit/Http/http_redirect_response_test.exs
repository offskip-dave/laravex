defmodule Tests.Unit.Http.HttpRedirectResponseTest do
  use ExUnit.Case, async: true

  alias Laravex.Support.Helpers

  test "normalizes backslashes in the URI authority like browsers" do
    resp = Helpers.redirect("https:\\\\evil.test\\path")
    location = resp.headers |> Enum.find_value(fn {k, v} -> if k == "location", do: v end)

    assert location =~ "https://"
    refute location =~ "\\"
  end
end
