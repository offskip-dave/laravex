defmodule Tests.Unit.Http.HttpUrlSignerTest do
  use ExUnit.Case, async: true

  alias Laravex.Http.UrlSigner
  alias Laravex.Http.Request

  test "signed URLs validate and reject non-scalar expires" do
    future = System.system_time(:second) + 3600
    path = UrlSigner.sign("/foo", expires: future)
    assert UrlSigner.valid?(path)

    req =
      struct(Request,
        path: "/foo",
        query: %{"expires" => ["99999999999"], "signature" => "x"}
      )

    refute UrlSigner.valid?(req)
  end
end
