defmodule Tests.Unit.Validation.ValidationNotInRuleTest do
  use ExUnit.Case, async: true

  alias Laravex.Validation

  test "rejects values equal as strings or numbers" do
    assert {:error, _} = Validation.validate(%{"x" => "01"}, %{"x" => ["not_in:1"]})
    assert {:error, _} = Validation.validate(%{"x" => "+1"}, %{"x" => ["not_in:1"]})
    assert {:error, _} = Validation.validate(%{"x" => "1.0"}, %{"x" => ["not_in:1"]})
    assert {:ok, _} = Validation.validate(%{"x" => "2"}, %{"x" => ["not_in:1"]})
  end

  test "rejects when any array element matches a listed value" do
    assert {:error, _} = Validation.validate(%{"x" => ["9", "1"]}, %{"x" => ["not_in:1"]})
    assert {:ok, _} = Validation.validate(%{"x" => ["9", "2"]}, %{"x" => ["not_in:1"]})
  end

  test "does not match nested arrays against listed scalars" do
    assert {:ok, _} = Validation.validate(%{"x" => [[1]]}, %{"x" => ["not_in:1"]})
  end
end
