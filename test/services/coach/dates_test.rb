require "test_helper"

# #61: Rails-made date labels for the coach's tool results.
class Coach::DatesTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 11, 26)

  test "days: 'Nov 15' this year, 'May 20, 2027' another year; months: 'November' or 'June 2028'" do
    assert_equal "Nov 15", Coach::Dates.day("2026-11-15", TODAY)
    assert_equal "May 20, 2027", Coach::Dates.day("2027-05-20", TODAY)
    assert_equal "Dec 3, 2025", Coach::Dates.day(Date.new(2025, 12, 3), TODAY)
    assert_equal "November", Coach::Dates.month("2026-11", TODAY)
    assert_equal "June 2028", Coach::Dates.month("2028-06", TODAY)
    assert_equal "soon", Coach::Dates.day("soon", TODAY), "not a date: left as it is"
  end

  # #52 (server): Home's "imported through" line, in the client's weekday style.
  test "weekday_day: 'Sun, Nov 29' this year, 'Wed, Dec 31, 2025' another year" do
    assert_equal "Sun, Nov 29", Coach::Dates.weekday_day("2026-11-29", TODAY)
    assert_equal "Fri, Nov 20", Coach::Dates.weekday_day(Date.new(2026, 11, 20), TODAY)
    assert_equal "Wed, Dec 31, 2025", Coach::Dates.weekday_day("2025-12-31", TODAY)
    assert_equal "soon", Coach::Dates.weekday_day("soon", TODAY), "not a date: left as it is"
  end

  test "labelled: a label next to every date and month, nested too; dates in coverage notes replaced; nothing else touched" do
    result = {
      "from" => "2026-11-01", "count" => 3, "amount" => "12.40", "id" => "2026",
      "payoff" => { "payoff_month" => "2028-06", "months" => 19 },
      "items" => [{ "due_on" => "2027-01-02", "name" => "Rent" }],
      "coverage_note" => "Your data starts on 2025-12-01. Your data runs through 2026-11-15."
    }
    out = Coach::Dates.labelled(result, TODAY)
    assert_equal ["2026-11-01", "Nov 1"], out.values_at("from", "from_label")
    assert_equal ["2028-06", "June 2028"], out["payoff"].values_at("payoff_month", "payoff_month_label")
    assert_equal "Jan 2, 2027", out["items"].first["due_on_label"]
    assert_equal "Your data starts on Dec 1, 2025. Your data runs through Nov 15.", out["coverage_note"]
    assert_equal [3, "12.40", "2026", 19, "Rent"], [out["count"], out["amount"], out["id"], out["payoff"]["months"], out["items"].first["name"]]
    assert_not out.key?("amount_label")
    assert_not out.key?("id_label"), "a bare year isn't a date"
  end
end
