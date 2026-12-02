defmodule Tests.Unit.Validation.ValidationRuleTest do
  use ExUnit.Case, async: true

  alias Laravex.Validation.Rule

  test "unique and exists accumulate where clauses" do
    rule =
      Rule.unique("users", "email")
      |> Rule.where("active", 1)
      |> Rule.where("tenant_id", 9)

    assert length(rule.wheres) == 2
    assert rule.type == :unique

    exists = Rule.exists("users") |> Rule.where_not_null("email")
    assert hd(exists.wheres) == {:not_null, "email"}
  end
end
