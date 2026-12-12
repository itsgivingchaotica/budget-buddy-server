require "net/http"
require "openssl"
require "securerandom"
require "socket"

# KINDE-ENV (separate Kinde development environment), D-055: proves that a
# sign-in from the Development environment is useless against production.
#
#   bin/rails kinde:env_proof      (the owner runs it, on the Mac)
#
# 1. Signs in through the browser as a Development user (authorization code +
#    PKCE, the mobile app's own flow, so no client secret).
# 2. Control: this server's own verifier must ACCEPT the token. Without this, a
#    401 from production could just mean the token was broken.
# 3. Sends the same token to production, which must answer Rails' own 401.
#
# The token stays in this process's memory: never printed, logged, written to
# disk or passed on a command line. The request is a read (GET /accounts), not
# GET /me, so even a wrongly accepted token couldn't create a production user.
class KindeEnvProof
  class Failed < StandardError; end

  DEV_AUDIENCE = "https://api-dev.budgetbuddy.app".freeze
  CALLBACK_PORT = 8765
  CALLBACK = "http://localhost:#{CALLBACK_PORT}/callback".freeze
  SIGN_IN_TIMEOUT_SECONDS = 300
  PRODUCTION_HOST = /\A[a-z0-9]+\.cloudfront\.net\z/

  def initialize(client_id:, production_url:, verifier: Authenticatable.verifier, out: $stdout)
    @client_id = client_id.to_s.strip
    @production = URI.parse(production_url.to_s.strip.chomp("/"))
    @verifier = verifier
    @out = out
  rescue URI::InvalidURIError
    raise Failed, "the production address isn't a valid URL"
  end

  def call
    check_config!
    check_token!(sign_in)
  end

  def check_config!
    raise Failed, "KINDE_AUDIENCE isn't #{DEV_AUDIENCE}: bb-server/.env still points at production's Kinde" unless @verifier.audience == DEV_AUDIENCE
    raise Failed, "the client ID is empty" if @client_id.empty?
    return if @production.is_a?(URI::HTTPS) && PRODUCTION_HOST.match?(@production.host.to_s) && @production.path.empty?

    raise Failed, "the production address must look like https://dxxxx.cloudfront.net (no path)"
  end

  def check_token!(token)
    begin
      @verifier.verify(token)
    rescue Kinde::TokenVerifier::InvalidToken => e
      raise Failed, "the development server's own check refused the token (#{e.reason}), so this run proves nothing"
    end
    @out.puts "ok: the development server accepts this token (issuer, audience and signature)"

    response = get_production(token)
    check_response!(response)
    @out.puts "ok: production refused the same token: 401 from Rails"
    @out.puts "PASS: a Development sign-in can't reach production"
  end

  private

  # CloudFront or Caddy could also refuse a request, so check it's the API's 401.
  def check_response!(response)
    code = response.code.to_s
    raise Failed, "production answered #{code}, not 401" unless code == "401"
    return if response.body.to_s.delete(" ") == Authenticatable::UNAUTHORIZED_BODY.to_json && response["WWW-Authenticate"].to_s.start_with?("Bearer")

    raise Failed, "production answered 401, but not the API's own (something in front of Rails refused it)"
  end

  def get_production(token)
    request = Net::HTTP::Get.new(URI.join("#{@production}/", "api/v1/accounts"))
    request["Authorization"] = "Bearer #{token}"
    http(request)
  end

  def sign_in
    state = SecureRandom.hex(16)
    code_verifier = SecureRandom.urlsafe_base64(48)
    server = TCPServer.new("127.0.0.1", CALLBACK_PORT)
    @out.puts "Sign in as the simulator test user in the browser window that opens (an email code)."
    system("open", authorize_url(state, code_verifier))
    exchange(wait_for_code(server, state), code_verifier)
  rescue Errno::EADDRINUSE
    raise Failed, "port #{CALLBACK_PORT} is in use"
  ensure
    server&.close
  end

  def authorize_url(state, code_verifier)
    challenge = Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(code_verifier), padding: false)
    query = { client_id: @client_id, redirect_uri: CALLBACK, response_type: "code", scope: "openid",
              audience: DEV_AUDIENCE, state:, code_challenge: challenge, code_challenge_method: "S256" }
    "#{@verifier.issuer}/oauth2/auth?#{URI.encode_www_form(query)}"
  end

  # Serves the browser until Kinde's redirect arrives (browsers also ask for
  # /favicon.ico, and may open a connection without sending anything).
  def wait_for_code(server, state)
    deadline = now + SIGN_IN_TIMEOUT_SECONDS
    loop do
      left = deadline - now
      raise Failed, "no sign-in within #{SIGN_IN_TIMEOUT_SECONDS / 60} minutes" if left <= 0 || !server.wait_readable(left)

      socket = server.accept
      begin
        line = socket.wait_readable(5) ? socket.gets(8192).to_s : ""
        path, query = line.split(" ")[1].to_s.split("?", 2)
        found = path == "/callback"
        text = found ? "Done. Go back to the terminal." : "Not found"
        socket.write("HTTP/1.1 #{found ? '200 OK' : '404 Not Found'}\r\nContent-Type: text/plain\r\nContent-Length: #{text.bytesize}\r\nConnection: close\r\n\r\n#{text}")
        return code_from(query, state) if found
      rescue Errno::EPIPE, Errno::ECONNRESET
        next
      ensure
        socket.close
      end
    end
  end

  def code_from(query, state)
    params = URI.decode_www_form(query.to_s).to_h
    raise Failed, "the sign-in answer doesn't match this run (state)" unless params["state"] == state

    params["code"].presence || raise(Failed, "Kinde didn't complete the sign-in")
  end

  def exchange(code, code_verifier)
    request = Net::HTTP::Post.new(URI("#{@verifier.issuer}/oauth2/token"))
    request.set_form_data(grant_type: "authorization_code", client_id: @client_id, redirect_uri: CALLBACK, code:, code_verifier:)
    response = http(request)
    # Only the status: the body could hold a token.
    raise Failed, "Kinde refused to issue a token (HTTP #{response.code})" unless response.code.to_s == "200"

    JSON.parse(response.body)["access_token"].presence || raise(Failed, "Kinde's answer had no access token")
  rescue JSON::ParserError
    raise Failed, "Kinde's answer wasn't JSON", cause: nil
  end

  def http(request)
    Net::HTTP.start(request.uri.host, request.uri.port, use_ssl: true, open_timeout: 10, read_timeout: 20) { |c| c.request(request) }
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
