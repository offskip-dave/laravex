defmodule Tests.Unit.Http.HttpRequestTest do
  use ExUnit.Case, async: true

  alias Laravex.Http.Request

  test "is_json? is case-insensitive" do
    req = Request.capture("POST", "/", %{"content-type" => "APPLICATION/JSON"}, ~s({"a":1}))
    assert Request.is_json?(req)
    assert req.params["a"] == 1

    refute Request.is_json?(Request.capture("POST", "/", %{"content-type" => "Text/Plain"}, "x"))
  end

  test "prefetch? recognizes Sec-Purpose prefetch and prerender parameters" do
    assert Request.prefetch?(struct(Request, headers: %{"sec-purpose" => "prefetch;prerender"}))
    assert Request.prefetch?(struct(Request, headers: %{"purpose" => "prefetch"}))
    refute Request.prefetch?(struct(Request, headers: %{"sec-purpose" => "navigate"}))
  end

  test "is? matches path patterns and pattern lists" do
    assert Request.is?(struct(Request, path: "/api"), "api")
    assert Request.is?(struct(Request, path: "/api"), ["api", "api/*"])
    assert Request.is?(struct(Request, path: "/api/users"), "api/*")
    refute Request.is?(struct(Request, path: "/api"), "api/*")
    refute Request.is?(struct(Request, path: "/web"), ["api", "api/*"])
  end
end
