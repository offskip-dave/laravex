defmodule Tests.Unit.Http.HttpSameOriginTest do
  use ExUnit.Case, async: false

  alias Laravex.Http.Request
  alias Laravex.Http.Response

  setup do
    Process.put(
      :laravex_request,
      struct(Request, path: "/baz/buzz", headers: %{"host" => "example.com"})
    )

    on_exit(fn -> Process.delete(:laravex_request) end)
    :ok
  end

  test "enforce_same_origin rebuilds the target and drops userinfo" do
    resp =
      Response.redirect("https://user:secret@example.com/foo")
      |> Response.enforce_same_origin("fallback")

    assert Response.location(resp) == "https://example.com/foo"
  end

  test "enforce_same_origin removes percent-encoded backslash userinfo" do
    resp =
      Response.redirect("https://evil.com%5C@example.com/foo")
      |> Response.enforce_same_origin("fallback")

    location = Response.location(resp)
    assert location == "https://example.com/foo" or location == "fallback"
    refute location =~ "evil.com"
  end

  test "enforce_same_origin falls back for a relative target" do
    resp = Response.redirect("/foo") |> Response.enforce_same_origin("fallback")
    assert Response.location(resp) == "fallback"
  end

  test "enforce_same_origin falls back for another host" do
    resp =
      Response.redirect("https://evil.test/foo")
      |> Response.enforce_same_origin("fallback")

    assert Response.location(resp) == "fallback"
  end
end
