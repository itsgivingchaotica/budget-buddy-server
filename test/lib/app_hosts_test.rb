require "test_helper"

# DS1 (demo and cost safety): production answers only to the origin's name.
# The same middleware and settings as config/environments/production.rb.
class AppHostsTest < ActiveSupport::TestCase
  ORIGIN = "origin.budgetbuddy.siobhan-ebert.dev".freeze

  def status(host, path: "/api/v1/me")
    app = ->(_env) { [200, {}, ["ok"]] }
    guard = ActionDispatch::HostAuthorization.new(app, AppHosts.from(ORIGIN), exclude: AppHosts::EXCLUDE)
    guard.call(Rack::MockRequest.env_for("https://#{host}#{path}", "HTTP_HOST" => host)).first
  end

  test "the origin's name is answered; any other host is refused with 403" do
    assert_equal 200, status(ORIGIN)
    assert_equal 200, status("ORIGIN.budgetbuddy.siobhan-ebert.dev"), "host names ignore case"
    ["d1abc2def3.cloudfront.net", "evil.example", "x.#{ORIGIN}", "#{ORIGIN}.evil.example", "3.140.0.1", "localhost"].each do |host|
      assert_equal 403, status(host), host
    end
  end

  test "only GET /up is exempt (the container's health check)" do
    assert_equal 200, status("127.0.0.1", path: "/up")
    assert_equal 403, status("127.0.0.1", path: "/up/../api/v1/me")
    assert_equal 403, status("127.0.0.1", path: "/upx")
  end

  test "APP_HOSTS must be a list of plain host names, never empty" do
    assert_equal [ORIGIN, "b.example"], AppHosts.from(" #{ORIGIN} , b.example ,")
    [nil, "", " , ", "*", ".example.com", "https://#{ORIGIN}", "#{ORIGIN}:443", "#{ORIGIN}/x", "localhost"].each do |value|
      assert_raises(AppHosts::Missing, value.inspect) { AppHosts.from(value) }
    end
  end
end
