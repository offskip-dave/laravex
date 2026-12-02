defmodule Tests.Unit.Validation.ValidationDimensionsRuleTest do
  use ExUnit.Case, async: true

  alias Laravex.Validation
  alias Laravex.Http.UploadedFile

  test "rejects SVG unless another rule explicitly allows it" do
    svg =
      UploadedFile.new(%{filename: "x.svg", content_type: "image/svg+xml", contents: "<svg/>"})

    assert {:error, _} =
             Validation.validate(%{"avatar" => svg}, %{"avatar" => ["dimensions:min_width=1"]})

    assert {:ok, _} =
             Validation.validate(%{"avatar" => svg}, %{
               "avatar" => ["image:allow_svg", "dimensions:min_width=1"]
             })

    assert {:ok, _} =
             Validation.validate(%{"avatar" => svg}, %{
               "avatar" => ["mimes:svg", "dimensions:min_width=1"]
             })

    assert {:ok, _} =
             Validation.validate(%{"avatar" => svg}, %{
               "avatar" => ["mimetypes:image/svg+xml", "dimensions:min_width=1"]
             })
  end
end
