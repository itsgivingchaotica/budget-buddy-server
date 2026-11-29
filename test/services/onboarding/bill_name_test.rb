require "test_helper"

# K-2 (tidy bill names), D-034 point 3: one hand-written case (or more) per
# rule in Onboarding::BillName. Descriptions are synthetic.
class Onboarding::BillNameTest < ActiveSupport::TestCase
  def tidy(text) = Onboarding::BillName.tidy(text)

  test "rule 1: .COM / .NET / .ORG at the end of a word is dropped" do
    assert_equal "Netflix", tidy("NETFLIX.COM")
    assert_equal "Hulu Plus", tidy("HULU.NET PLUS")
    assert_equal "Redcross", tidy("REDCROSS.ORG")
  end

  test "rule 2: store IDs are dropped" do
    assert_equal "Planet Fitness", tidy("PLANET FITNESS #0412")
    assert_equal "City Water Bill", tidy("CITY WATER STORE 0042 BILL")
    assert_equal "Gym Club", tidy("GYM CLUB STR #12")
  end

  test "rule 3: noise words are dropped (USA, INC, LLC, PAYMENT, PMT, AUTOPAY…)" do
    assert_equal "Spotify", tidy("SPOTIFY USA")
    assert_equal "Northstar Student Loan", tidy("NORTHSTAR STUDENT LOAN PAYMENT")
    assert_equal "Geico Auto", tidy("GEICO AUTO PMT")
    assert_equal "Comcast Xfinity", tidy("COMCAST XFINITY INC.")
    assert_equal "Brightside Insurance", tidy("BRIGHTSIDE INSURANCE LLC AUTOPAY")
  end

  test "rule 4: trailing numbers and codes with digits are dropped" do
    assert_equal "Geico Auto", tidy("GEICO AUTO PMT 8812")
    assert_equal "Verizon Wireless", tidy("VERIZON WIRELESS X8812 0427")
    assert_equal "Route 66 Diner", tidy("ROUTE 66 DINER"), "a number inside the name stays"
  end

  test "rule 5: Title Case, small joining words in lower case, words with & unchanged" do
    assert_equal "Oak Property Management Rent", tidy("OAK PROPERTY MANAGEMENT RENT")
    assert_equal "Bank of the West", tidy("BANK OF THE WEST")
    assert_equal "The Gym", tidy("THE GYM"), "a small word first stays capitalized"
    assert_equal "AT&T Wireless", tidy("AT&T WIRELESS")
    assert_equal "Icloud Storage", tidy("icloud storage")
  end

  test "rule 6: nothing left → the original in Title Case; blank stays blank" do
    assert_equal "Payment 1234", tidy("PAYMENT 1234")
    assert_equal "", tidy("  ")
  end
end
