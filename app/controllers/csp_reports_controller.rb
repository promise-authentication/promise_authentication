# Receives the browser's report when a page breaks the (report-only)
# Content-Security-Policy. Browsers send these without cookies or a CSRF
# token, as application/csp-report JSON.
class CspReportsController < ActionController::Base
  skip_forgery_protection

  # Public and cheap, but each report can write a row. A page load
  # reports each violation once, so this only bites floods.
  rate_limit to: 60, within: 1.minute, store: RateLimitConcern::STORE

  def create
    report = JSON.parse(request.raw_post)['csp-report']
    CspViolation.record!(report) if report.is_a?(Hash)
    head :no_content
  rescue JSON::ParserError
    head :bad_request
  end
end
