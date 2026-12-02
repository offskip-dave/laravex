defmodule Tests.Unit.Http.Middleware.TransformsRequestTest do
  use ExUnit.Case, async: true

  alias Laravex.Http.Request
  alias Laravex.Http.Middleware.TrimStrings
  alias Laravex.Http.Middleware.ConvertEmptyStringsToNull
  alias Laravex.Http.Exceptions.PostTooLargeException

  test "trims nested string params and converts empty strings to null" do
    req =
      struct(Request,
        params: %{"name" => "  Ada  ", "nested" => %{"city" => "  X  ", "empty" => ""}}
      )

    assert {:ok, trimmed} = TrimStrings.handle(req, [])
    assert trimmed.params["name"] == "Ada"
    assert trimmed.params["nested"]["city"] == "X"

    assert {:ok, nulled} = ConvertEmptyStringsToNull.handle(trimmed, [])
    assert nulled.params["nested"]["empty"] == nil
  end

  test "raises when cumulative input key bytes exceed the limit" do
    huge_key = String.duplicate("k", 1024)
    chunk = Map.new(1..21_000, fn i -> {"#{huge_key}_#{i}", "v"} end)
    req = struct(Request, params: chunk)

    assert_raise PostTooLargeException, fn ->
      TrimStrings.handle(req, [])
    end
  end
end
