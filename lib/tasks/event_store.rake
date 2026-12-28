namespace :event_store do
  desc 'Remove the IP address rails_event_store used to record in every event'
  task drop_remote_ips: [:environment] do
    puts "#{EventStoreMetadata.drop_remote_ips!} events no longer hold an IP address"
  end
end
