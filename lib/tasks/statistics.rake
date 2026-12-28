namespace :statistics do
  desc "Delete visit statistics older than Statistics::RETENTION (see /privacy)"
  task sweep: [:environment] do
    Statistics.sweep_old!
  end

  desc "Mask tokens, e-mail addresses and codes in stored visit URLs (one-off, see TrackedUrl)"
  task scrub_visit_urls: [:environment] do
    puts "#{Statistics.scrub_visit_urls!} visits scrubbed"
  end
end
