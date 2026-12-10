defmodule Tests.Unit.Validation.ValidationValidatorTest do
  use ExUnit.Case, async: true

  alias Laravex.Validation
  alias Laravex.Support.Str

  test "email rule rejects invalid addresses" do
    assert Str.is_email?("a@b.c")
    refute Str.is_email?("a@")
    refute Str.is_email?("a\n@b.com")
    refute Str.is_email?(String.duplicate("a", 250) <> "@b.co")
    assert {:error, _} = Validation.validate(%{"email" => "not-an-email"}, %{"email" => "email"})
  end

  test "not_regex fails on match" do
    assert {:ok, _} = Validation.validate(%{"x" => "hello"}, %{"x" => ["not_regex:foo"]})
    assert {:error, _} = Validation.validate(%{"x" => "foobar"}, %{"x" => ["not_regex:foo"]})
  end

  test "numeric rules reject extreme scientific exponents" do
    assert {:error, _} =
             Validation.validate(%{"n" => "1e100000"}, %{"n" => ["numeric", "gt:0"]})

    assert {:error, _} =
             Validation.validate(%{"n" => "1E-100000"}, %{"n" => ["numeric", "multiple_of:1"]})
  end

  test "string rules reject non-string values" do
    assert {:error, _} = Validation.validate(%{"x" => 123}, %{"x" => ["lowercase"]})
    assert {:error, _} = Validation.validate(%{"x" => ["a"]}, %{"x" => ["ascii"]})
    assert {:error, _} = Validation.validate(%{"x" => ["a"]}, %{"x" => ["starts_with:a"]})
  end

  test "date comparison fails on non-date values without raising" do
    assert {:error, _} =
             Validation.validate(%{"d" => [1, 2]}, %{"d" => ["after:2020-01-01"]})
  end

  test "custom messages replace :attribute without rewriting the label" do
    assert {:error, errors} =
             Validation.validate(%{}, %{"name" => "required"},
               messages: %{"name.required" => "Need :attribute"},
               attributes: %{"name" => "full name"}
             )

    assert hd(errors["name"]) =~ "Need full name"
  end

  test "merge_files_with_input lets blank input yield to uploaded files" do
    files = %{"avatar" => %{name: "a.png"}}
    merged = Validation.merge_files_with_input(%{"avatar" => ""}, files)
    assert merged["avatar"] == files["avatar"]

    merged2 = Validation.merge_files_with_input(%{"avatar" => "keep"}, files)
    assert merged2["avatar"] == "keep"
  end
end
