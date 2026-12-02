defmodule Tests.Unit.JsonSchema.JsonSchemaRulesTest do
  use ExUnit.Case, async: true

  alias Laravex.JsonSchema

  test "derives validation rules from a schema" do
    rules =
      JsonSchema.rules(%{
        "type" => "object",
        "required" => ["email"],
        "properties" => %{
          "email" => %{"type" => "string", "format" => "email", "maxLength" => 254},
          "age" => %{"type" => "integer", "minimum" => 0}
        }
      })

    assert "required" in rules["email"]
    assert "email" in rules["email"]
    assert "max:254" in rules["email"]
    assert "integer" in rules["age"]
  end

  test "uniqueItems maps to the distinct rule" do
    rules =
      JsonSchema.rules(%{
        "type" => "object",
        "properties" => %{
          "tags" => %{"type" => "array", "uniqueItems" => true}
        }
      })

    assert "distinct" in rules["tags"]
  end
end
