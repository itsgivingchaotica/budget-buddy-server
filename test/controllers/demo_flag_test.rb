require "test_helper"

# DS1 (demo and cost safety): the demo flag can't be set through the API.
class DemoFlagTest < ActionDispatch::IntegrationTest
  test "PATCH /users/:id ignores demo" do
    patch api_v1_user_url(users(:one)), params: { user: { first_name: "Changed", demo: true } }, headers: auth_headers, as: :json
    assert_response :success
    assert_equal ["Changed", false], users(:one).reload.then { [_1.first_name, _1.demo] }
  end

  test "GET /me never shows or sets the flag" do
    get api_v1_me_url, params: { demo: true }, headers: auth_headers
    assert_response :success
    assert_not response.parsed_body.key?("demo")
    assert_not users(:one).reload.demo?
  end
end
