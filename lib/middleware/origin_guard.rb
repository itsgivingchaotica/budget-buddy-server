# frozen_string_literal: true

require "digest"
require "ipaddr"
require "json"

# D-051 (verifying requests come from our CloudFront), DK2 (production image).
#
# Our CloudFront distribution adds a secret header (X-Origin-Verify) to every
# request it sends to this server, replacing any value the visitor sent.
#
# - Valid secret: the request came through our distribution, so its
#   CloudFront-Viewer-Address header can be trusted. The visitor's address
#   becomes REMOTE_ADDR, which Rack::Attack and Rails read.
# - No valid secret: 403. The one exception is GET /up from inside the app's
#   own container (the health check and the deploy script).
#
# Two secrets are accepted, current and previous, so the secret can be rotated
# without downtime. Only their digests are kept, and the header is removed
# before anything else runs, so nothing later can log it.
class OriginGuard
  class ConfigurationError < StandardError; end

  CURRENT = "ORIGIN_VERIFY_SECRET"
  PREVIOUS = "ORIGIN_VERIFY_SECRET_PREVIOUS"
  MIN_SECRET_LENGTH = 32

  SECRET_HEADER = "HTTP_X_ORIGIN_VERIFY"
  VIEWER_HEADER = "HTTP_CLOUDFRONT_VIEWER_ADDRESS"
  # A visitor can put anything in these, so they never decide the address.
  FORWARDING_HEADERS = %w[HTTP_X_FORWARDED_FOR HTTP_FORWARDED HTTP_CLIENT_IP HTTP_X_REAL_IP].freeze

  HEALTH_PATH = "/up"
  LOOPBACK = %w[127.0.0.1 ::1].freeze
  FORBIDDEN_BODY = JSON.generate(error: "forbidden").freeze

  # Digests of the configured secrets. Error messages name the variable, never
  # its value.
  def self.digests_from(env)
    current = env[CURRENT].to_s.strip
    previous = env[PREVIOUS].to_s.strip
    raise ConfigurationError, "#{CURRENT} must be set" if current.empty?

    { CURRENT => current, PREVIOUS => previous }.reject { |_, value| value.empty? }.map do |name, value|
      if value.length < MIN_SECRET_LENGTH
        raise ConfigurationError, "#{name} must be at least #{MIN_SECRET_LENGTH} characters"
      end

      Digest::SHA256.digest(value)
    end
  end

  # The IP address in a CloudFront-Viewer-Address value, or nil if it can't be
  # read. AWS documents "198.51.100.10:46532" (address:port) and gives no IPv6
  # example, so IPv6 is accepted with or without brackets and port.
  def self.viewer_ip(value)
    text = value.to_s.strip
    candidates =
      case text
      when /\A(\d{1,3}(?:\.\d{1,3}){3})(?::\d{1,5})?\z/ then [$1]
      when /\A\[([0-9a-fA-F:.]+)\](?::\d{1,5})?\z/ then [$1]
      when /\A([0-9a-fA-F:.]+):\d{1,5}\z/ then [$1, text] # the last group is the port
      when /\A[0-9a-fA-F:.]+\z/ then [text]
      else []
      end
    candidates.each do |candidate|
      return IPAddr.new(candidate).native.to_s
    rescue IPAddr::Error
      next
    end
    nil
  end

  def initialize(app, digests:, logger: nil)
    @app = app
    @digests = digests
    @logger = logger
  end

  def call(env)
    secret = env.delete(SECRET_HEADER)
    viewer = env.delete(VIEWER_HEADER)

    if valid?(secret)
      use_viewer_address(env, viewer)
      @app.call(env)
    elsif own_health_check?(env)
      @app.call(env)
    else
      [403, { "content-type" => "application/json" }, [FORBIDDEN_BODY]]
    end
  end

  private

  # Compares digests in constant time, and always checks every secret.
  def valid?(secret)
    given = Digest::SHA256.digest(secret.to_s)
    @digests.map { |digest| OpenSSL.fixed_length_secure_compare(digest, given) }.any?
  end

  def use_viewer_address(env, viewer)
    FORWARDING_HEADERS.each { |header| env.delete(header) }
    ip = self.class.viewer_ip(viewer)
    if ip
      env["REMOTE_ADDR"] = ip
    else
      # The proxy's address stays, so these visitors share one rate limit.
      @logger&.warn("OriginGuard: CloudFront-Viewer-Address missing or unreadable")
    end
  end

  # REMOTE_ADDR is the real connection here. Anything that came through Caddy
  # arrives from Caddy's address and carries X-Forwarded-For.
  def own_health_check?(env)
    env["PATH_INFO"] == HEALTH_PATH &&
      %w[GET HEAD].include?(env["REQUEST_METHOD"]) &&
      LOOPBACK.include?(env["REMOTE_ADDR"]) &&
      FORWARDING_HEADERS.none? { |header| env.key?(header) }
  end
end
