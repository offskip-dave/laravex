defmodule Tests.Unit.Support.SupportCollectionTest do
  use ExUnit.Case, async: true

  alias Laravex.Support.Collection
  alias Laravex.Support.LazyCollection

  test "random does not call a string as a global function" do
    c = Collection.new([1, 2, 3])
    picked = Collection.random(c, "length")
    assert picked in [1, 2, 3]
  end

  test "random accepts a numeric string count" do
    c = Collection.new([1, 2, 3, 4])
    picked = Collection.random(c, "2")
    assert Collection.count(picked) == 2
  end

  test "lazy sole raises when duplicate keys yield multiple items" do
    lazy =
      LazyCollection.make(%{})
      |> then(fn _ ->
        %LazyCollection{
          stream: Stream.map([{"id", "first"}, {"id", "second"}], & &1)
        }
      end)

    assert_raise ArgumentError, fn -> LazyCollection.sole(lazy) end
  end

  test "lazy select preserves keys" do
    lazy = LazyCollection.make(%{"id" => 1, "name" => "Ada", "email" => "a@b.c"})
    selected = LazyCollection.select(lazy, ["name", "id"])

    assert LazyCollection.to_list(selected) == [{"id", 1}, {"name", "Ada"}] or
             Enum.sort(LazyCollection.to_list(selected)) == [{"id", 1}, {"name", "Ada"}]
  end
end
