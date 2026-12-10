defmodule Tests.Unit.View.AttributeBagTest do
  use ExUnit.Case, async: true

  alias Laravex.View.AttributeBag

  test "escapes attribute values in to_html" do
    bag =
      AttributeBag.new(%{"class" => "btn"})
      |> AttributeBag.merge(%{"title" => "x\"onclick=alert(1)"})

    html = AttributeBag.to_html(bag)
    assert html =~ "title=\"x&quot;onclick=alert(1)\""
    refute html =~ "title=\"x\"onclick"
  end

  test "merge preserves closure defaults" do
    callback = fn -> "foo" end
    bag = AttributeBag.new(%{}) |> AttributeBag.merge(%{"callback" => callback})
    assert AttributeBag.get(bag, "callback") == callback
  end
end
