namespace :csp do
  desc "Summarise Content-Security-Policy violations reported in the last 7 days"
  task report: [:environment] do
    rows = CspViolation.summary
    puts 'no CSP violations reported in the last 7 days' if rows.empty?
    rows.each do |(directive, blocked, document, source), count|
      puts "#{count.to_s.rjust(6)}  #{directive}  #{blocked}  on #{document}#{"  from #{source}" if source.present?}"
    end
  end
end
