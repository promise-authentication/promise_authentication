# What the event store records about the request an event came from.
#
# rails_event_store's default adds the client's full IP address to every
# event. Events live in the user's own stream, so that would be a per-account
# history of IP addresses — /privacy promises IPs are masked before anything
# is stored and that statistics are not linked to an account. Nothing reads
# it, so only the request id is kept.
module EventStoreMetadata
  def self.for_request(env)
    { request_id: ActionDispatch::Request.new(env).uuid }
  end

  # Removes remote_ip from the metadata of events recorded before the above.
  # The events' data is not touched. Returns the number of events changed.
  def self.drop_remote_ips!
    changed = 0
    RailsEventStoreActiveRecord::Event.select(:id, :metadata).find_each(batch_size: 1000) do |event|
      metadata = SafeYAMLSerializer.load(event.metadata)
      next unless metadata.is_a?(Hash) && metadata.key?(:remote_ip)

      RailsEventStoreActiveRecord::Event.where(id: event.id)
                                        .update_all(metadata: SafeYAMLSerializer.dump(metadata.except(:remote_ip)))
      changed += 1
    end
    changed
  end
end
