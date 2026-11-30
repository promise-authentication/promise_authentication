# A JSON serializer for faraday-http-cache that also stores binary bodies
# (relying parties' logos): strings that aren't valid UTF-8 are kept as
# {"__base64__" => ...}. Plain JSON can't hold them, and Marshal, which can,
# must not load data that came from other people's servers.
module BinarySafeJson
  MARKER = '__base64__'.freeze

  module_function

  def dump(object) = JSON.generate(encode(object))

  def load(string) = decode(JSON.parse(string))

  def encode(value)
    case value
    when Hash then value.to_h { |k, v| [k.to_s, encode(v)] }
    when Array then value.map { |v| encode(v) }
    when String
      utf8 = value.dup.force_encoding(Encoding::UTF_8)
      utf8.valid_encoding? ? utf8 : { MARKER => Base64.strict_encode64(value) }
    else value
    end
  end

  def decode(value)
    case value
    when Hash
      return Base64.strict_decode64(value[MARKER]) if value.keys == [MARKER]

      value.transform_values { |v| decode(v) }
    when Array then value.map { |v| decode(v) }
    else value
    end
  end
end
