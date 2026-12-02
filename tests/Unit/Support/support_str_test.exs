defmodule Tests.Unit.Support.SupportStrTest do
  use ExUnit.Case, async: true

  alias Laravex.Support.Str

  test "is_blank? and is_not_blank?" do
    assert Str.is_blank?("")
    assert Str.is_blank?(nil)
    assert Str.is_blank?("   ")
    refute Str.is_blank?("ok")
    assert Str.is_not_blank?("ok")
    refute Str.is_not_blank?("")
  end
end
