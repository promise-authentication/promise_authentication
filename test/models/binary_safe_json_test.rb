require 'test_helper'

class BinarySafeJsonTest < ActiveSupport::TestCase
  test 'round-trips text, binary and nested values' do
    binary = "\x89PNG\r\n\x1A\n\xFF\x00".b
    data = { 'status' => 200, 'body' => binary, 'headers' => { 'x' => 'tekst æøå' }, 'list' => [binary, 'a', nil, 1.5] }

    assert_equal data, BinarySafeJson.load(BinarySafeJson.dump(data))
  end

  test 'stores plain JSON, with binary strings as base64' do
    dumped = BinarySafeJson.dump({ body: "\xFF".b, text: 'hi' })

    assert_equal({ 'body' => { '__base64__' => '/w==' }, 'text' => 'hi' }, JSON.parse(dumped))
  end
end
