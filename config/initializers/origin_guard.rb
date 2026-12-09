# D-051 (verifying requests come from our CloudFront). Production refuses to
# boot without ORIGIN_VERIFY_SECRET. Elsewhere there's no CloudFront, so the
# guard is off.
#
# First in the stack: it must run before the host check, the request log and
# Rack::Attack (which needs the visitor's real address).
if Rails.env.production?
  require Rails.root.join("lib/middleware/origin_guard").to_s

  Rails.application.config.middleware.insert_before 0, OriginGuard,
    digests: OriginGuard.digests_from(ENV), logger: Rails.logger
end
