require 'test_helper'
require 'ostruct'

class RailsEventStoreSerializerTest < ActiveSupport::TestCase
  test 'events round-trip through the event store' do
    event_store = Rails.configuration.event_store
    at = Time.zone.now.round
    event_store.publish(RubyEventStore::Event.new(data: { user_id: 'u1', at: at }), stream_name: 'test')

    event = event_store.read.stream('test').last
    assert_equal 'u1', event.data[:user_id]
    assert_equal at, event.data[:at]
  end

  test 'refuses to instantiate other classes' do
    payload = YAML.dump(OpenStruct.new(a: 1))

    assert_raises(Psych::DisallowedClass) { SafeYAMLSerializer.load(payload) }
  end

  test 'the event store refuses a tampered row' do
    event_store = Rails.configuration.event_store
    event_store.publish(RubyEventStore::Event.new(data: { user_id: 'u1' }), stream_name: 'tampered')
    RailsEventStoreActiveRecord::Event.update_all(data: YAML.dump(OpenStruct.new(a: 1)))

    assert_raises(Psych::DisallowedClass) { event_store.read.stream('tampered').to_a }
  end

  test 'loads the types our events contain' do
    data = { user_id: 'u1', at: Time.zone.now.round, on: Date.new(2026, 11, 27) }

    assert_equal data, SafeYAMLSerializer.load(SafeYAMLSerializer.dump(data))
  end
end
