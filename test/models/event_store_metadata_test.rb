require 'test_helper'

class EventStoreMetadataTest < ActiveSupport::TestCase
  setup do
    @event_store = Rails.configuration.event_store
  end

  def request_env
    Rack::MockRequest.env_for('/', 'REMOTE_ADDR' => '203.0.113.7', 'action_dispatch.request_id' => 'req-1')
  end

  test 'an event published during a request records its id, not the IP address' do
    @event_store.with_request_metadata(request_env) do
      @event_store.publish(RubyEventStore::Event.new(data: { user_id: 'u1' }), stream_name: 'request')
    end

    metadata = @event_store.read.stream('request').last.metadata.to_h
    assert_equal 'req-1', metadata[:request_id]
    assert_not metadata.key?(:remote_ip)
  end

  test 'requests through the app record no IP address' do
    assert_includes Rails.application.middleware.map(&:klass), RailsEventStore::Middleware

    inner = lambda do |_env|
      @event_store.publish(RubyEventStore::Event.new(data: { user_id: 'u1' }), stream_name: 'app')
      [200, {}, []]
    end
    RailsEventStore::Middleware.new(inner).call(request_env)

    metadata = @event_store.read.stream('app').last.metadata.to_h
    assert_equal 'req-1', metadata[:request_id]
    assert_not metadata.key?(:remote_ip)
  end

  test 'drop_remote_ips! removes the IP address from older events and nothing else' do
    @event_store.with_metadata(remote_ip: '203.0.113.7', request_id: 'old') do
      @event_store.publish(RubyEventStore::Event.new(data: { user_id: 'u1' }), stream_name: 'old')
    end
    @event_store.publish(RubyEventStore::Event.new(data: { user_id: 'u2' }), stream_name: 'new')

    assert_equal 1, EventStoreMetadata.drop_remote_ips!
    assert_equal 0, EventStoreMetadata.drop_remote_ips!

    old = @event_store.read.stream('old').last
    assert_not old.metadata.to_h.key?(:remote_ip)
    assert_equal 'old', old.metadata[:request_id]
    assert old.metadata[:timestamp]
    assert_equal 'u1', old.data[:user_id]
    assert_equal 'u2', @event_store.read.stream('new').last.data[:user_id]
  end
end
