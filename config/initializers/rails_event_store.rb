require 'aggregate_root'

# Events are stored as YAML. Loading them with YAML.unsafe_load would let
# anyone who can write a row to event_store_events instantiate arbitrary Ruby
# objects in the app. safe_load only revives plain data plus the types our
# events actually contain (verified 2026-11-27: every event in production loads
# with exactly these).
module SafeYAMLSerializer
  PERMITTED_CLASSES = [
    Symbol, Time, Date, DateTime,
    ActiveSupport::TimeWithZone, ActiveSupport::TimeZone
  ].freeze

  def self.dump(value) = YAML.dump(value)

  def self.load(serialized) = YAML.safe_load(serialized, permitted_classes: PERMITTED_CLASSES, aliases: false)
end

Rails.configuration.to_prepare do
  Rails.configuration.event_store = event_store = RailsEventStore::Client.new(
    mapper: RubyEventStore::Mappers::Default.new(serializer: SafeYAMLSerializer),
    request_metadata: EventStoreMetadata.method(:for_request)
  )

  event_store.subscribe_to_all_events( Authentication::EventListener )

  AggregateRoot.configure do |config|
    config.default_event_store = event_store
  end
end
