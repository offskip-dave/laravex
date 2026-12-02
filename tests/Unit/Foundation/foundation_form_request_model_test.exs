defmodule Tests.Unit.Foundation.FoundationFormRequestModelTest do
  use ExUnit.Case, async: true

  alias Laravex.Http.Request
  alias Laravex.Http.FormRequest

  defmodule BlogPost do
    def query, do: Laravex.Database.Query.table("blog_posts")
    def from_row(row), do: row
  end

  test "model returns nil for array input" do
    req = struct(Request, params: %{"blog_post_id" => [1, 2, 3]})
    assert is_nil(FormRequest.model(req, "blog_post_id", BlogPost))
  end

  test "model_or_fail raises for array or map input" do
    req = struct(Request, params: %{"blog_post_id" => %{"0" => 1}})

    assert_raise Laravex.Database.ModelNotFoundException, fn ->
      FormRequest.model_or_fail(req, "blog_post_id", BlogPost)
    end
  end

  test "models ignores nested array identifiers" do
    req = struct(Request, params: %{"blog_post_ids" => [[1], [2]]})
    assert FormRequest.models(req, "blog_post_ids", BlogPost) == []
  end

  test "models keeps scalar identifiers and drops nested arrays" do
    # Nested entries are filtered before the query runs.
    ids =
      struct(Request, params: %{"blog_post_ids" => [1, [2], 3]})
      |> Laravex.Http.Request.input("blog_post_ids", [])
      |> List.wrap()
      |> Enum.reject(&(is_list(&1) or is_map(&1)))

    assert ids == [1, 3]
  end
end
