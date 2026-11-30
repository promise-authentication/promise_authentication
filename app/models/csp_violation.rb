# Content-Security-Policy violations browsers report while the policy runs
# report-only, counted per day. Only what's needed to fix the policy is kept:
# the directive, the blocked origin (or keyword such as 'inline'), and paths
# without query strings — those carry e-mail addresses and codes here.
class CspViolation < ApplicationRecord
  # Reports come from anyone; don't let junk grow the table without bound.
  MAX_ROWS_PER_DAY = 500

  def self.record!(report)
    attributes = {
      day: Date.current,
      directive: report['effective-directive'].presence || report['violated-directive'].to_s.split.first.to_s,
      blocked: origin_or_keyword(report['blocked-uri']),
      document_path: path_only(report['document-uri']),
      source: path_only(report['source-file'])
    }.transform_values { |v| v.is_a?(String) ? v.truncate(200) : v }
    return if attributes[:directive].blank?

    existing = where(attributes)
    return existing.update_all('count = count + 1') if existing.exists?
    return if where(day: Date.current).count >= max_rows_per_day

    create!(attributes.merge(count: 1))
  rescue ActiveRecord::RecordNotUnique
    where(attributes).update_all('count = count + 1')
  end

  def self.max_rows_per_day = MAX_ROWS_PER_DAY

  def self.origin_or_keyword(value)
    uri = URI.parse(value.to_s)
    uri.host ? "#{uri.scheme}://#{uri.host}" : value.to_s
  rescue URI::InvalidURIError
    'invalid'
  end

  def self.path_only(value)
    uri = URI.parse(value.to_s)
    uri.host ? "#{uri.host}#{uri.path}" : uri.path.to_s
  rescue URI::InvalidURIError
    'invalid'
  end

  def self.summary(since: 7.days.ago.to_date)
    where('day >= ?', since)
      .group(:directive, :blocked, :document_path, :source).sum(:count)
      .sort_by { |_, count| -count }
  end
end
