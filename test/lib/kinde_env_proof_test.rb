require "test_helper"
require "rake"

# KINDE-ENV (separate Kinde development environment), D-055: the proof must not
# pass for the wrong reason, and must never show the token.
class KindeEnvProofTest < ActiveSupport::TestCase
  URL = "https://d123abc.cloudfront.net".freeze
  Response = Struct.new(:code, :body, :auth) { def [](name) = name == "WWW-Authenticate" ? auth : nil }
  RAILS_401 = Response.new("401", '{"error":"unauthorized"}', 'Bearer realm="budget-buddy"')

  def proof(response: RAILS_401, url: URL, client_id: "abc", audience: KindeEnvProof::DEV_AUDIENCE)
    @out = StringIO.new
    verifier = Kinde::TokenVerifier.new(issuer: AuthTestHelper::ISSUER, audience:, jwks_fetcher: -> { AuthTestHelper::JWKS })
    KindeEnvProof.new(client_id:, production_url: url, verifier:, out: @out).tap do |p|
      @sent = sent = []
      p.define_singleton_method(:http) { |request| sent << request; response }
    end
  end

  def token(aud: KindeEnvProof::DEV_AUDIENCE)
    claims = { sub: "kp_dev", iss: AuthTestHelper::ISSUER, aud: [aud], exp: 1.hour.from_now.to_i }
    JWT.encode(claims, AuthTestHelper::SIGNING_KEY, "RS256", kid: AuthTestHelper::KID)
  end

  def assert_fails(pattern, &)
    assert_match pattern, assert_raises(KindeEnvProof::Failed, &).message
  end

  test "passes when development accepts the token and production's API answers 401" do
    jwt = token
    proof.check_token!(jwt)

    assert_match(/^PASS/, @out.string)
    assert_not_includes @out.string, jwt
    assert_equal ["GET", "#{URL}/api/v1/accounts", "Bearer #{jwt}"], [@sent[0].method, @sent[0].uri.to_s, @sent[0]["Authorization"]]
  end

  test "a token development itself refuses proves nothing and is never sent" do
    assert_fails(/invalid_audience.*proves nothing/) { proof.check_token!(token(aud: "https://api.budgetbuddy.app")) }
    assert_empty @sent
  end

  test "fails when production accepts the token (200, or 403 for a user it doesn't know)" do
    %w[200 403].each do |code|
      assert_fails(/answered #{code}, not 401/) { proof(response: Response.new(code, "{}", nil)).check_token!(token) }
    end
  end

  test "fails on a 401 that isn't the API's own" do
    assert_fails(/not the API's own/) { proof(response: Response.new("401", "<html>", "Bearer")).check_token!(token) }
    assert_fails(/not the API's own/) { proof(response: Response.new("401", RAILS_401.body, nil)).check_token!(token) }
  end

  test "refuses to start with production's audience, no client ID or a wrong address" do
    assert_fails(/still points at production/) { proof(audience: "https://api.budgetbuddy.app").check_config! }
    assert_fails(/client ID is empty/) { proof(client_id: " \n").check_config! }
    ["http://d123abc.cloudfront.net", "https://example.com", "https://d1.cloudfront.net.example.com", "#{URL}/api/v1", ""].each do |url|
      assert_fails(/must look like/) { proof(url:).check_config! }
    end
    assert_nil proof(url: "#{URL}/\n").check_config!
  end

  test "signs in with PKCE through the local callback and keeps the code and token out of the output" do
    p = proof(response: Response.new("200", { access_token: "the-token" }.to_json, nil))
    p.define_singleton_method(:system) do |_open, url|
      state = URI.decode_www_form(URI(url).query).to_h.fetch("state")
      Thread.new do
        ["/favicon.ico", "/callback?code=the-code&state=#{state}"].each { |path| Net::HTTP.get(URI("http://127.0.0.1:#{KindeEnvProof::CALLBACK_PORT}#{path}")) }
      end
    end

    assert_equal "the-token", p.send(:sign_in)
    form = URI.decode_www_form(@sent[0].body).to_h
    assert_equal ["the-code", KindeEnvProof::CALLBACK], form.values_at("code", "redirect_uri")
    assert_not form.key?("client_secret")
    assert_no_match(/the-code|the-token/, @out.string)
  end

  test "both rake tasks refuse to run outside development, and nobody is unlinked" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("kinde:unlink_users")
    before = User.order(:id).pluck(:id, :kinde_id)
    assert before.any? { |_, kinde_id| kinde_id }

    %w[kinde:unlink_users kinde:env_proof].each do |name|
      _out, err = capture_io { assert_raises(SystemExit) { Rake::Task[name].execute } }
      assert_match(/only in development/, err)
    end
    assert_equal before, User.order(:id).pluck(:id, :kinde_id)
  end

  test "refuses a callback whose state doesn't match" do
    assert_fails(/state/) { proof.send(:code_from, "code=x&state=other", "expected") }
  end
end
