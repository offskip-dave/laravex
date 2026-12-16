defmodule Tests.Unit.Support.SupportCollectionSpreadTest do
  use ExUnit.Case, async: true

  alias Laravex.Support.Collection

  test "each_spread does not mutate chunks" do
    c = Collection.new([1, "a", 2, "b"]) |> Collection.chunk(2)

    Collection.each_spread(c, fn number, character, key ->
      send(self(), {:spread, number, character, key})
    end)

    assert_received {:spread, 1, "a", 0}
    assert_received {:spread, 2, "b", 1}

    assert Collection.all(c) |> Enum.map(&Collection.all/1) == [[1, "a"], [2, "b"]]
  end

  test "map_spread does not mutate chunks" do
    c = Collection.new([1, "a", 2, "b"]) |> Collection.chunk(2)

    mapped =
      Collection.map_spread(c, fn number, character, key ->
        "#{number}-#{character}-#{key}"
      end)

    assert Collection.all(mapped) == ["1-a-0", "2-b-1"]
    assert Collection.all(c) |> Enum.map(&Collection.all/1) == [[1, "a"], [2, "b"]]
  end
end
