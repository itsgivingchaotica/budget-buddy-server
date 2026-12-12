# DS1 (demo and cost safety): the host names production answers to (Rails'
# host authorization, against DNS rebinding and Host header attacks).
#
# APP_HOSTS is a comma-separated list. In production it holds only the origin's
# name: CloudFront doesn't forward the visitor's Host (INF1, managed policy
# AllViewerExceptHostHeader), so every real request arrives with
# Host: origin.budgetbuddy.siobhan-ebert.dev and the CloudFront address never
# reaches Rails. A plain name never matches its subdomains ("x.origin…" is
# refused). An empty list would switch the check off, so it raises instead.
# GET /up is exempt: the container's own health check asks for 127.0.0.1.
module AppHosts
  class Missing < StandardError; end

  module_function

  def from(value)
    hosts = value.to_s.split(",").map(&:strip).reject(&:empty?)
    raise Missing, "APP_HOSTS must list the host names this server answers to" if hosts.empty?
    raise Missing, "APP_HOSTS takes plain host names (no scheme, path, port or leading dot)" unless hosts.all? { |h| h.match?(/\A[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+\z/i) }

    hosts
  end

  EXCLUDE = ->(request) { request.path == "/up" }
end
