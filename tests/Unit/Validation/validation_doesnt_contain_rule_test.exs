defmodule Tests.Unit.Validation.ValidationDoesntContainRuleTest do
  use ExUnit.Case, async: true

  alias Laravex.Validation

  test "compares typed list elements as strings against parameters" do
    assert {:error, _} = Validation.validate(%{"tags" => [1]}, %{"tags" => ["doesnt_contain:1"]})

    assert {:error, _} =
             Validation.validate(%{"tags" => [true]}, %{"tags" => ["doesnt_contain:true"]})

    assert {:ok, _} = Validation.validate(%{"tags" => [2]}, %{"tags" => ["doesnt_contain:1"]})
  end

  test "keeps strict string comparison so scientific-looking strings do not match zero" do
    assert {:ok, _} =
             Validation.validate(%{"tags" => ["0e123"]}, %{"tags" => ["doesnt_contain:0"]})
  end

  test "ignores nested array elements" do
    assert {:ok, _} = Validation.validate(%{"tags" => [[1]]}, %{"tags" => ["doesnt_contain:1"]})
  end
end
