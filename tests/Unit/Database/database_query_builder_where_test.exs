defmodule Tests.Unit.Database.DatabaseQueryBuilderWhereTest do
  use ExUnit.Case, async: true

  alias Laravex.Database.Query

  test "where with a null operator keeps a non-null value" do
    q = Query.table("users") |> Query.where("email", nil, "a@b.c")
    sql = Query.to_sql(q)

    assert sql =~ "email = ?"
    assert q.bindings == ["a@b.c"]
  end

  test "where with a null operator and null value is IS NULL" do
    q = Query.table("users") |> Query.where("email", nil, nil)
    assert Query.to_sql(q) =~ "email IS NULL"
  end

  test "short-form whereNot treats the second argument as the value" do
    for value <- ["<>", "!=", "=", "<=>", ">", "like"] do
      q = Query.table("users") |> Query.where_not("email", value)
      assert Query.to_sql(q) =~ "NOT email = ?"
      assert q.bindings == [value]
    end
  end

  test "short-form whereNot treats null as a null check" do
    q = Query.table("users") |> Query.where_not("email", nil)
    assert Query.to_sql(q) =~ "NOT email IS NULL"
    assert q.bindings == []
  end

  test "where_column with a null operator uses equality" do
    q = Query.table("users") |> Query.where_column("created_at", nil, "updated_at")
    assert Query.to_sql(q) =~ "created_at = updated_at"
  end
end
