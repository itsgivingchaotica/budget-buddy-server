# frozen_string_literal: true

require "test_helper"
require Rails.root.join("lib/middleware/origin_guard").to_s

# D-051 (verifying requests come from our CloudFront).
# bin/smoke-production-image checks the same rules on the real image, behind
# Caddy, including what Caddy and Rails log.
class OriginGuardTest < ActiveSupport::TestCase
  CURRENT = "current-secret-#{'a' * 32}"
  PREVIOUS = "previous-secret-#{'b' * 32}"
  PROXY = "172.18.0.4"

  setup do
    @seen = nil
    @log = StringIO.new
  end

  def guard(current: CURRENT, previous: PREVIOUS)
    digests = OriginGuard.digests_from("ORIGIN_VERIFY_SECRET" => current, "ORIGIN_VERIFY_SECRET_PREVIOUS" => previous)
    app = ->(env) { @seen = env.dup; [200, {}, ["ok"]] }
    OriginGuard.new(app, digests:, logger: Logger.new(@log))
  end

  def request(path = "/api/v1/me", method: "GET", from: PROXY, secret: nil, viewer: nil, guard: self.guard, **headers)
    env = Rack::MockRequest.env_for(path, method:, "REMOTE_ADDR" => from)
    env["HTTP_X_ORIGIN_VERIFY"] = secret if secret
    env["HTTP_CLOUDFRONT_VIEWER_ADDRESS"] = viewer if viewer
    headers.each { |name, value| env["HTTP_#{name.to_s.upcase}"] = value }
    guard.call(env)
  end

  test "the current and the previous secret are accepted" do
    assert_equal 200, request(secret: CURRENT).first
    assert_equal 200, request(secret: PREVIOUS).first
  end

  test "a missing, empty or wrong secret gets 403 and never reaches the app" do
    [nil, "", "wrong", CURRENT[0..-2], "#{CURRENT}x", "#{CURRENT}, #{CURRENT}"].each do |secret|
      status, _headers, body = request(secret:)
      assert_equal 403, status, secret.inspect
      assert_equal({ "error" => "forbidden" }, JSON.parse(body.join))
    end
    assert_nil @seen
  end

  test "after a rotation the old secret stops working" do
    rotated = guard(current: "new-secret-#{'c' * 32}", previous: "")
    assert_equal 403, request(secret: CURRENT, guard: rotated).first
    assert_equal 403, request(secret: "", guard: rotated).first, "an unset previous secret never matches"
  end

  test "the visitor's address comes only from CloudFront's header" do
    request(secret: CURRENT, viewer: "198.51.100.10:46532",
            x_forwarded_for: "203.0.113.99", client_ip: "203.0.113.98", forwarded: "for=203.0.113.97")
    assert_equal "198.51.100.10", @seen["REMOTE_ADDR"]
    assert_equal "198.51.100.10", Rack::Attack::Request.new(@seen).ip
    assert_equal "198.51.100.10", ActionDispatch::RemoteIp.new(->(env) { env["action_dispatch.remote_ip"].to_s }).call(@seen)
  end

  test "an unreadable address keeps the proxy's address, whatever X-Forwarded-For says" do
    request(secret: CURRENT, viewer: "not-an-address", x_forwarded_for: "203.0.113.99")
    assert_equal PROXY, Rack::Attack::Request.new(@seen).ip
    assert_includes @log.string, "missing or unreadable"
    assert_not_includes @log.string, "not-an-address"
  end

  test "reads IPv4 and IPv6 viewer addresses" do
    {
      "198.51.100.10:46532" => "198.51.100.10",
      "198.51.100.10" => "198.51.100.10",
      "[2001:db8::1]:46532" => "2001:db8::1",
      "[2001:db8::1]" => "2001:db8::1",
      "2001:db8::1:46532" => "2001:db8::1",
      "2001:db8::1:4711" => "2001:db8::1", # a 4-digit port could pass for part of the address
      "2001:0db8:0:0:0:0:0:1:443" => "2001:db8::1",
      "2001:db8:1:2:3:4:5:6" => "2001:db8:1:2:3:4:5:6",
      "2001:db8::1" => "2001:db8::1",
      "::ffff:198.51.100.10:46532" => "198.51.100.10"
    }.each { |value, ip| assert_equal ip, OriginGuard.viewer_ip(value), value }

    [nil, "", "999.1.1.1:80", "198.51.100.10:46532, 1.2.3.4", "10.0.0.0/8", "localhost", "198.51.100.10\n1.2.3.4"].each do |value|
      assert_nil OriginGuard.viewer_ip(value), value.inspect
    end
  end

  test "/up from inside the container needs no secret" do
    assert_equal 200, request("/up", from: "127.0.0.1").first
    assert_equal 200, request("/up", from: "::1", method: "HEAD").first
  end

  test "the /up exception covers nothing else" do
    assert_equal 403, request("/up").first, "through the proxy"
    assert_equal 403, request("/up", x_forwarded_for: "127.0.0.1").first, "claiming to be local"
    assert_equal 403, request("/up", from: "127.0.0.1", x_forwarded_for: "203.0.113.9").first, "forwarded by a local proxy"
    assert_equal 403, request("/up", from: "127.0.0.1", method: "POST").first
    assert_equal 403, request("/up/../api/v1/me", from: "127.0.0.1").first
    assert_equal 403, request("/api/v1/me", from: "127.0.0.1").first
  end

  test "the secret can't reach a log" do
    middleware = guard
    request(secret: CURRENT, viewer: "bad", guard: middleware)
    assert_not @seen.key?("HTTP_X_ORIGIN_VERIFY"), "removed before the app, its loggers and its error pages"
    assert_not_includes @seen.values.grep(String).join("\n"), CURRENT
    request("/up", from: "127.0.0.1", secret: "#{CURRENT}-typo", guard: middleware)
    assert_not @seen.key?("HTTP_X_ORIGIN_VERIFY"), "also removed when it's wrong"
    request(secret: "#{CURRENT}-typo", guard: middleware)

    assert_not_includes @log.string, CURRENT
    assert_not_includes middleware.inspect, CURRENT
    assert_not_includes middleware.inspect, PREVIOUS
  end

  test "refuses to start without a long enough secret, and doesn't print it" do
    [{}, { "ORIGIN_VERIFY_SECRET" => "  " }, { "ORIGIN_VERIFY_SECRET_PREVIOUS" => PREVIOUS }].each do |env|
      error = assert_raises(OriginGuard::ConfigurationError) { OriginGuard.digests_from(env) }
      assert_equal "ORIGIN_VERIFY_SECRET must be set", error.message
    end

    short = "s" * 31
    [{ "ORIGIN_VERIFY_SECRET" => short },
     { "ORIGIN_VERIFY_SECRET" => CURRENT, "ORIGIN_VERIFY_SECRET_PREVIOUS" => short }].each do |env|
      error = assert_raises(OriginGuard::ConfigurationError) { OriginGuard.digests_from(env) }
      assert_match(/at least 32 characters/, error.message)
      assert_not_includes error.message, short
    end
  end
end
