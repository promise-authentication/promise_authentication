require 'test_helper'

# Every outbound request goes to a host a relying party chose. These tests
# play a hostile or broken party: endless bodies, lying headers, servers that
# stall or drip, redirects.
class Authentication::RelyingPartyOutboundLimitsTest < ActiveSupport::TestCase
  setup do
    @described_class = Authentication::RelyingParty
    @relying_party = @described_class.new(id: 'hello.world')
  end

  teardown do
    @described_class.open_timeout = @described_class::OPEN_TIMEOUT
    @described_class.read_timeout = @described_class::READ_TIMEOUT
    @described_class.fetch_deadline = @described_class::FETCH_DEADLINE
  end

  # A real server on localhost, because WebMock reads the whole body before
  # handing it on and so can't show that we stop reading. The handler gets
  # the client socket after the request has been read.
  def with_server(handler)
    server = TCPServer.new('127.0.0.1', 0)
    thread = Thread.new do
      loop do
        client = server.accept
        Thread.new(client) do |socket|
          nil until socket.gets.to_s.strip.empty?
          handler.call(socket)
        rescue IOError, SystemCallError
          nil
        ensure
          socket.close
        end
      end
    end
    # The server is on loopback over plain http, which PublicDestination
    # refuses; these tests are about the limits, not the destination.
    @described_class.public_destinations_only = false
    WebMock.disable!
    yield "http://127.0.0.1:#{server.addr[1]}"
  ensure
    WebMock.enable!
    thread&.kill
    server&.close
  end

  ENDLESS_CHUNKED = lambda do |socket|
    socket.write "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nTransfer-Encoding: chunked\r\n\r\n"
    chunk = 'x' * 65_536
    loop { socket.write "#{chunk.bytesize.to_s(16)}\r\n#{chunk}\r\n" }
  end

  test 'a chunked body without content length is cut off past 1MB' do
    with_server(ENDLESS_CHUNKED) do |root|
      Timeout.timeout(5) do
        assert_raises(@described_class::BoundedBody::TooLarge) do
          @described_class.http_client(cache: false).get("#{root}/logo.png")
        end
        assert_nil @described_class.fetch("#{root}/logo.png")
      end
    end
  end

  test 'logo data is nil when the head promises a small logo and the download never ends' do
    head = "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: 7\r\nConnection: close\r\n\r\n"
    handler = lambda do |socket|
      @heads = (@heads || 0) + 1
      @heads == 1 ? socket.write(head) : ENDLESS_CHUNKED.call(socket)
    end

    with_server(handler) do |root|
      @relying_party.logo_url = "#{root}/logo.png"
      Timeout.timeout(5) { assert_nil @relying_party.logo_data }
    end
  end

  test 'logo data is nil when the download sends far more than its content length says' do
    headers = { 'Content-Type' => 'image/png', 'Content-Length' => '7' }
    stub_request(:head, 'https://hello.world/logo.png').to_return(status: 200, headers: headers)
    stub_request(:get, 'https://hello.world/logo.png').to_return(status: 200, body: 'x' * 2_097_152, headers: headers)
    @relying_party.logo_url = 'https://hello.world/logo.png'

    assert_nil @relying_party.logo_data
  end

  test 'a well-known larger than 1MB counts as unreachable' do
    stub_request(:get, 'https://huge.example/.well-known/promise.json')
      .to_return(status: 200, body: { name: 'x' * 2_097_152 }.to_json)

    assert @described_class.find('huge.example').well_known_unavailable
  end

  test 'a server that stops answering hits the read timeout' do
    @described_class.read_timeout = 0.2
    stall = ->(socket) { socket.write "HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\n"; sleep 5 }

    with_server(stall) do |root|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      assert_nil @described_class.fetch("#{root}/.well-known/promise.json")
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 3
    end
  end

  test 'a server that drips its body slower than the deadline is given up on' do
    @described_class.fetch_deadline = 0.5
    drip = lambda do |socket|
      socket.write "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: 1000\r\n\r\n"
      loop { socket.write 'x'; sleep 0.05 }
    end

    with_server(drip) do |root|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      assert_nil @described_class.fetch("#{root}/logo.png")
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 2
    end
  end

  test 'logo data does not follow redirects' do
    image = { 'Content-Type' => 'image/png', 'Content-Length' => '7' }
    elsewhere = stub_request(:any, 'https://elsewhere.example/logo.png')
                .to_return(status: 200, body: 'PNGDATA', headers: image)
    @relying_party.logo_url = 'https://hello.world/logo.png'

    # A redirect on the head: no image there, so no download.
    stub_request(:head, 'https://hello.world/logo.png')
      .to_return(status: 302, headers: { 'Location' => 'https://elsewhere.example/logo.png' })
    assert_nil @relying_party.logo_data

    # A head that looks fine, then a redirect on the download.
    stub_request(:head, 'https://hello.world/logo.png').to_return(status: 200, headers: image)
    stub_request(:get, 'https://hello.world/logo.png')
      .to_return(status: 302, headers: { 'Location' => 'https://elsewhere.example/logo.png' })
    assert_nil @relying_party.logo_data

    assert_not_requested elsewhere
  end

  test 'a well-known that times out falls back to the last good copy' do
    @described_class.fetch_deadline = 0.3
    url = 'https://slow.example/.well-known/promise.json'

    Rails.stub :cache, ActiveSupport::Cache::MemoryStore.new do
      stub_request(:get, url).to_return(status: 200, body: { allowed_redirect_uris: ['app://authenticate'] }.to_json)
      @described_class.find('slow.example')

      stub_request(:get, url).to_return { sleep 2 }
      relying_party = @described_class.find('slow.example')

      assert_nil relying_party.well_known_unavailable
      assert_match %r{\Aapp://authenticate\?id_token=},
                   relying_party.redirect_uri(id_token: 'a', login_configuration: { redirect_uri: 'app://authenticate' })
    end
  end

  test 'only a validated logo is cached' do
    image = { 'Content-Type' => 'image/png', 'Content-Length' => '7' }
    head = stub_request(:head, 'https://hello.world/logo.png').to_return(status: 200, headers: image)
    @relying_party.logo_url = 'https://hello.world/logo.png'

    Rails.stub :cache, ActiveSupport::Cache::MemoryStore.new do
      stub_request(:get, 'https://hello.world/logo.png').to_return(status: 200, body: 'HTML', headers: { 'Content-Type' => 'text/html' })
      assert_nil @relying_party.logo_data

      stub_request(:get, 'https://hello.world/logo.png').to_return(status: 200, body: 'PNGDATA', headers: image)
      2.times { assert_equal "data:image/png;base64,#{Base64.strict_encode64('PNGDATA')}", @relying_party.logo_data }
    end
    assert_requested head, times: 2
  end
end
