module Statistics
  # Visit statistics are kept this long, as promised in the privacy
  # policy (/privacy) — keep the two in sync. Sign-in events are exempt:
  # they hold only the pairwise per-service ID and feed the all-time
  # per-relying-party usage counts.
  RETENTION = 6.months

  def self.table_name_prefix
    'statistics_'
  end

  def self.sweep_old!
    cutoff = RETENTION.ago

    Ahoy::Event.where('time < ?', cutoff).delete_all
    Ahoy::Visit.where('started_at < ?', cutoff).delete_all
  end

  # Visits stored before Ahoy::Store#track_visit scrubbed URLs: mask them
  # the same way. The landing page is always on our own host, so its host
  # tells which referrers are ours. Returns how many visits changed.
  def self.scrub_visit_urls!
    changed = 0
    Ahoy::Visit.where.not(landing_page: nil).or(Ahoy::Visit.where.not(referrer: nil)).find_each do |visit|
      own_host = URI.parse(visit.landing_page.to_s).host rescue nil
      scrubbed = {
        landing_page: TrackedUrl.scrub(visit.landing_page, own_host: own_host),
        referrer: TrackedUrl.scrub(visit.referrer, own_host: own_host)
      }
      next if scrubbed == visit.slice(:landing_page, :referrer).symbolize_keys

      visit.update_columns(scrubbed)
      changed += 1
    end
    changed
  end
end
