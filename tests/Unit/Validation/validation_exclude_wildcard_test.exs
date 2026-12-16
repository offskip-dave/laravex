defmodule Tests.Unit.Validation.ValidationExcludeWildcardTest do
  use ExUnit.Case, async: true

  alias Laravex.Validation

  test "exclude removes attributes when array keys contain dots" do
    data = %{"items" => %{"a.b" => %{"name" => "n", "role" => "admin"}}}
    rules = %{"items.*.name" => "string", "items.*.role" => "exclude"}

    assert {:ok, validated} = Validation.validate(data, rules)
    item = get_in(validated, ["items", "a.b"]) || validated["items"]["a.b"]
    assert item["name"] == "n"
    refute Map.has_key?(item, "role")
  end

  test "exclude removes attributes when array keys are asterisks" do
    data = %{"items" => %{"*" => %{"name" => "n", "role" => "admin"}}}
    rules = %{"items.*.name" => "string", "items.*.role" => "exclude"}

    assert {:ok, validated} = Validation.validate(data, rules)
    item = validated["items"]["*"]
    assert item["name"] == "n"
    refute Map.has_key?(item, "role")
  end

  test "exclude_if removes sibling attributes on list wildcards" do
    data = %{"items" => [%{"type" => "guest", "role" => "admin", "name" => "n"}]}
    rules = %{"items.*.name" => "string", "items.*.role" => "exclude_if:items.*.type,guest"}

    assert {:ok, validated} = Validation.validate(data, rules)
    assert hd(validated["items"])["name"] == "n"
    refute Map.has_key?(hd(validated["items"]), "role")
  end

  test "date rules compare against wildcard field values" do
    data = %{"rows" => [%{"start" => "2099-06-01", "end" => "2000-01-01"}]}
    rules = %{"rows.*.start" => "before:rows.*.end"}

    assert {:error, errors} = Validation.validate(data, rules)
    assert Map.has_key?(errors, "rows.0.start")
  end
end
