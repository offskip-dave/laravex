defmodule Tests.Unit.Database.DatabaseEloquentModelTest do
  use ExUnit.Case, async: true

  alias Laravex.Database.Model

  defmodule GuardedSample do
    def fillable, do: ["name"]
    def guarded, do: ["is_admin"]
  end

  test "mass-assignment normalizes hyphenated and camelCase guarded keys" do
    assert Model.normalize_attribute_key("is-admin") == "is_admin"
    assert Model.normalize_attribute_key("isAdmin") == "is_admin"

    refute Model.fillable?(GuardedSample, "is-admin")
    refute Model.fillable?(GuardedSample, "isAdmin")
    assert Model.fillable?(GuardedSample, "name")
    assert Model.guarded?(GuardedSample, "is-admin")
  end
end
