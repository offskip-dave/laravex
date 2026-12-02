defmodule Tests.Unit.View.RawTemplateTest do
  use ExUnit.Case, async: true

  alias Laravex.View.RawTemplate

  test "renders inline blade" do
    html =
      RawTemplate.render(
        RawTemplate.new("<p>{{ message }}</p>"),
        %{"message" => "hi"}
      )

    assert html =~ "<p>hi</p>"
  end
end
