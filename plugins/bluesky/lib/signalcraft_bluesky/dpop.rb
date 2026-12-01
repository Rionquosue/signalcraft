# frozen_string_literal: true

require "base64"
require "digest"
require "json"
require "openssl"
require "securerandom"

module SignalcraftBluesky
  # DPoP proofs for atproto OAuth (design specifications/11-9; RFC 9449): a
  # P-256 key per account, and an ES256-signed JWT per request naming the
  # method and URL, the server's nonce when it asked for one, and the access
  # token's hash on resource requests.
  class Dpop
    def self.generate = new(OpenSSL::PKey::EC.generate("prime256v1"))

    # From the private JWK kept (encrypted) with the account's credentials.
    def self.from_jwk(jwk)
      group = OpenSSL::PKey::EC::Group.new("prime256v1")
      x, y, d = %w[x y d].map { |k| Base64.urlsafe_decode64(jwk.fetch(k)) }
      point = OpenSSL::PKey::EC::Point.new(group, OpenSSL::BN.new("\x04".b + x + y, 2))
      sequence = OpenSSL::ASN1::Sequence([
        OpenSSL::ASN1::Integer(1), OpenSSL::ASN1::OctetString(d),
        OpenSSL::ASN1::ObjectId("prime256v1").tap { |o| o.tagging = :EXPLICIT; o.tag = 0; o.tag_class = :CONTEXT_SPECIFIC },
        OpenSSL::ASN1::BitString(point.to_octet_string(:uncompressed)).tap { |b| b.tagging = :EXPLICIT; b.tag = 1; b.tag_class = :CONTEXT_SPECIFIC }
      ])
      new(OpenSSL::PKey::EC.new(sequence.to_der))
    end

    def initialize(key)
      @key = key
    end

    def public_jwk
      bytes = @key.public_key.to_octet_string(:uncompressed)
      { "kty" => "EC", "crv" => "P-256", "x" => b64(bytes[1, 32]), "y" => b64(bytes[33, 32]) }
    end

    def private_jwk = public_jwk.merge("d" => b64(@key.private_key.to_s(2).rjust(32, "\x00".b)))

    # A proof for one request. `url` is used without its query or fragment.
    def proof(method, url, nonce: nil, access_token: nil)
      uri = URI(url)
      claims = { "jti" => SecureRandom.uuid, "htm" => method.to_s.upcase,
                 "htu" => "#{uri.scheme}://#{uri.host}#{":#{uri.port}" unless [80, 443].include?(uri.port)}#{uri.path}",
                 "iat" => Time.now.to_i }
      claims["nonce"] = nonce if nonce
      claims["ath"] = b64(Digest::SHA256.digest(access_token)) if access_token
      sign({ "typ" => "dpop+jwt", "alg" => "ES256", "jwk" => public_jwk }, claims)
    end

    private

    def sign(header, claims)
      input = "#{b64(JSON.generate(header))}.#{b64(JSON.generate(claims))}"
      der = @key.sign(OpenSSL::Digest.new("SHA256"), input)
      r, s = OpenSSL::ASN1.decode(der).value.map { |v| v.value.to_s(2).rjust(32, "\x00".b) }
      "#{input}.#{b64(r + s)}"
    end

    def b64(bytes) = Base64.urlsafe_encode64(bytes, padding: false)
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftBluesky::Dpop
# ============================================================================
#
# SignalcraftBluesky::Dpop (this file)
#   self.generate
#   self.from_jwk(jwk)        From the private JWK kept (encrypted) with the account's credentials.
#   initialize(key)
#   public_jwk
#   private_jwk
#   proof(method, url, nonce:, access_token:)  A proof for one request.
#   (private)
#   sign(header, claims)
#   b64(bytes)
