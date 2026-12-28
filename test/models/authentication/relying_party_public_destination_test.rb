require 'test_helper'

# Baldur's finding 4: the server fetched whatever url a client_id, a logo_url
# or a redirect pointed it at. Any public domain may still be a party (no
# allowlist, by design); what is refused is reaching inward.
class Authentication::RelyingPartyPublicDestinationTest < ActiveSupport::TestCase
  PUBLIC_IP = '93.184.215.14'.freeze

  setup do
    @described_class = Authentication::RelyingParty
    @public_destination = @described_class::PublicDestination
  end

  def resolve(table)
    @described_class.resolver = ->(host) { table.fetch(host, [PUBLIC_IP]) }
  end

  test 'a client_id must be a bare domain name' do
    ['127.0.0.1', '169.254.169.254', '[::1]', '::1', 'localhost', 'oase.app:8080', 'oase.app/x',
     'oase.app?x=1', 'oase.app#x', 'me@oase.app', 'oase.app.', '.oase.app', 'oase..app', '-oase.app',
     "oase.app\nevil.example", "#{'a' * 64}.app"].each do |id|
      assert_nil @described_class.find(id), id
    end
    assert_not_requested :any, /.*/

    %w[oase.app sub.example.co.uk xn--80ak6aa92e.xn--p1ai OASE.APP].each do |id|
      stub_request(:get, "https://#{id}/.well-known/promise.json").to_return(status: 200, body: '{}')
      assert @described_class.find(id), id
    end
  end

  test 'outside production-like envs a client_id is not checked' do
    @described_class.public_destinations_only = false
    stub_request(:get, 'https://localhost/.well-known/promise.json').to_return(status: 200, body: '{}')

    assert @described_class.find('localhost')
  end

  test 'public and non-public addresses' do
    %w[93.184.215.14 8.8.8.8 2606:4700:4700::1111].each do |ip|
      assert @public_destination.public_ip?(ip), ip
    end
    %w[0.0.0.0 10.1.2.3 100.64.0.1 127.0.0.1 169.254.169.254 172.16.0.1 172.31.255.255 192.168.1.1
       198.18.0.1 224.0.0.1 255.255.255.255 :: ::1 ::ffff:127.0.0.1 ::ffff:10.0.0.1 64:ff9b::a00:1
       2002:a00:1:: fc00::1 fd00:ec2::254 fe80::1 ff02::1 not-an-ip].each do |ip|
      assert_not @public_destination.public_ip?(ip), ip
    end
  end

  test 'a party whose domain resolves inward is unreachable and never requested' do
    resolve('inside.example' => ['10.0.0.5'])
    well_known = stub_request(:get, 'https://inside.example/.well-known/promise.json')

    assert @described_class.find('inside.example').well_known_unavailable
    assert_not_requested well_known
  end

  test 'one inward address among public ones is enough to refuse' do
    resolve('mixed.example' => [PUBLIC_IP, '127.0.0.1'])
    well_known = stub_request(:get, 'https://mixed.example/.well-known/promise.json')

    assert_nil @described_class.fetch('https://mixed.example/.well-known/promise.json')
    assert_not_requested well_known
  end

  test 'a domain that does not resolve is refused' do
    resolve('nowhere.example' => [])

    assert_nil @described_class.fetch('https://nowhere.example/.well-known/promise.json')
  end

  test 'only https on port 443 without credentials' do
    ['http://oase.app/logo.png', 'https://oase.app:8443/logo.png', 'https://me:pw@oase.app/logo.png',
     'https://127.0.0.1/logo.png', 'https://[::1]/logo.png', 'https://169.254.169.254/latest/meta-data/'].each do |url|
      stub_request(:any, url)
      assert_nil @described_class.fetch(url), url
      assert_not_requested :any, url
    end
  end

  test 'a public IP literal is allowed' do
    stub_request(:get, "https://#{PUBLIC_IP}/logo.png").to_return(status: 200, body: 'x')

    assert_equal 200, @described_class.fetch("https://#{PUBLIC_IP}/logo.png").status
  end

  test 'a refusal is logged' do
    resolve('inside.example' => ['10.0.0.5'])
    logged = []
    Rails.logger.stub :warn, ->(message) { logged << message } do
      @described_class.fetch('https://inside.example/.well-known/promise.json')
    end

    assert_equal ['Refused outbound request to a relying party: https://inside.example:443 resolves to 10.0.0.5'], logged
  end

  test 'every redirect is checked again' do
    resolve('inside.example' => ['192.168.0.10'])
    inside = stub_request(:any, /inside\.example|169\.254\.169\.254|http:/)
    stub_request(:get, 'https://party.example/.well-known/promise.json')
      .to_return(status: 302, headers: { 'Location' => 'https://inside.example/admin' })

    assert @described_class.find('party.example').well_known_unavailable

    stub_request(:get, 'https://party.example/.well-known/promise.json')
      .to_return(status: 301, headers: { 'Location' => 'https://169.254.169.254/latest/meta-data/' })
    assert @described_class.find('party.example').well_known_unavailable

    stub_request(:get, 'https://party.example/.well-known/promise.json')
      .to_return(status: 302, headers: { 'Location' => 'http://party.example/promise.json' })
    assert @described_class.find('party.example').well_known_unavailable

    assert_not_requested inside
  end

  test 'a redirect to another public host is still followed' do
    stub_request(:get, 'https://party.example/.well-known/promise.json')
      .to_return(status: 302, headers: { 'Location' => 'https://www.party.example/.well-known/promise.json' })
    stub_request(:get, 'https://www.party.example/.well-known/promise.json')
      .to_return(status: 200, body: { name: 'Party' }.to_json)

    assert_equal 'Party', @described_class.find('party.example').name
  end

  test 'a logo_url pointing inward is not downloaded' do
    resolve('inside.example' => ['127.0.0.1'])
    logo = stub_request(:any, 'https://inside.example/logo.png')
    relying_party = @described_class.new(id: 'party.example', logo_url: 'https://inside.example/logo.png')

    assert_nil relying_party.logo_data
    assert_not_requested logo
  end

  # DNS rebinding: the name answers public for the check and inward right
  # after. It is resolved once per request, and the connection goes to the
  # address that was checked.
  test 'the connection is pinned to the address that was checked' do
    answers = [[PUBLIC_IP], ['127.0.0.1']]
    @described_class.resolver = ->(_host) { answers.shift || ['127.0.0.1'] }
    stub_request(:get, 'https://rebind.example/.well-known/promise.json').to_return(status: 200, body: '{}')

    assert_equal 200, @described_class.fetch('https://rebind.example/.well-known/promise.json').status
    assert_equal [['127.0.0.1']], answers

    adapter = @described_class::PinnedNetHttp.new
    env = Faraday::Env.from(url: URI('https://rebind.example/'), request: Faraday::RequestOptions.new)
    assert_nil adapter.net_http_connection(env).ipaddr

    env[:pinned_ip] = PUBLIC_IP
    http = adapter.net_http_connection(env)
    assert_equal PUBLIC_IP, http.ipaddr
    assert_equal 'rebind.example', http.address
  end

  test 'the getting-started page of something that is not a party is not found' do
    get_page = ActionDispatch::Integration::Session.new(Rails.application)
    get_page.get '/admin/relying_parties/127.0.0.1'

    assert_equal 404, get_page.response.status
  end
end
