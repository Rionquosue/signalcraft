# frozen_string_literal: true

require "base64"
require "json"
require "time"

module SignalcraftBluesky
  # XRPC calls to the account's PDS through the host HTTP client, with
  # provider errors mapped to the host's normalized errors (02-5, Errors).
  class Client
    SP = SignalCraft::SocialPublisher
    HttpError = SignalCraft::HttpClient

    def initialize(http, pds, dpop: nil)
      @http = http
      @base = self.class.origin(pds)
      @dpop = dpop
    end

    # A client for the account's PDS that signs requests with DPoP when the
    # account signed in with atproto OAuth (11-9).
    def self.for(http, credentials, base = credentials["pds"])
      dpop = credentials["auth"] == "oauth" && credentials["dpop_jwk"] ? Dpop.from_jwk(credentials["dpop_jwk"]) : nil
      new(http, base, dpop: dpop)
    end

    # The session tokens under the names every addon uses; accounts saved
    # before the rename kept them as access_jwt and refresh_jwt.
    def self.access_token(credentials) = credentials["access_token"] || credentials["access_jwt"]
    def self.refresh_token(credentials) = credentials["refresh_token"] || credentials["refresh_jwt"]

    # An https origin for a host name; a full origin is kept as given.
    def self.origin(host_or_url)
      value = host_or_url.to_s.chomp("/")
      value.match?(%r{\Ahttps?://}) ? value : "https://#{value}"
    end

    # Queries (GET). `sent:` says whether a lost response may have had effects.
    def get(method, params = {}, token: nil)
      call(:get, "#{@base}/xrpc/#{method}?#{URI.encode_www_form(params)}", token: token, sent: false)
    end

    # Procedures (POST). A creating procedure whose response is lost has an
    # unknown outcome; the caller says so with `creates: true`.
    def post(method, body, token: nil, creates: false)
      call(:post, "#{@base}/xrpc/#{method}", json: body, token: token, sent: creates)
    end

    # Uploads raw bytes (com.atproto.repo.uploadBlob).
    def upload(method, bytes, content_type:, token:)
      call(:post, "#{@base}/xrpc/#{method}", body: bytes, content_type: content_type, token: token, sent: false)
    end

    # Streams a large upload (the video service) without holding it in memory.
    def upload_stream(method, params, size:, open:, content_type:, token:)
      call(:post, "#{@base}/xrpc/#{method}?#{URI.encode_www_form(params)}", stream: { size: size, open: open },
                                                                           content_type: content_type, token: token, sent: false)
    end

    private

    def call(verb, url, token:, sent:, json: nil, body: nil, content_type: nil, stream: nil, retried: false)
      headers = authorization(verb, url, token)
      headers["Content-Type"] = content_type if content_type
      options = { headers: headers, json: json, body: body }
      options[:stream] = stream if stream
      response = @http.public_send(verb, url, **options)
      # The PDS asks for a fresh DPoP nonce: once, with the nonce it gave.
      if @dpop && !retried && response.status == 401 && response.headers["dpop-nonce"] &&
         response.headers["www-authenticate"].to_s.include?("use_dpop_nonce")
        @nonce = response.headers["dpop-nonce"]
        return call(verb, url, token: token, sent: sent, json: json, body: body, content_type: content_type,
                               stream: stream, retried: true)
      end
      @nonce = response.headers["dpop-nonce"] if @dpop && response.headers["dpop-nonce"]
      data = begin
        response.body.to_s.empty? ? {} : JSON.parse(response.body)
      rescue JSON::ParserError
        {}
      end
      return data if response.success?

      raise error_for(response, data, sent)
    rescue HttpError::ConnectionFailed
      raise SP::TransientFailure.new("Bluesky could not be reached", delivery_state: "not_submitted")
    rescue HttpError::BlockedDestination => e
      raise SP::PermanentFailure.new("This Bluesky server can't be reached from SignalCraft: #{e.message}",
                                     delivery_state: "not_submitted")
    rescue HttpError::Error
      # The request may have arrived: a created record's outcome is unknown.
      raise SP::UnknownOutcome, "The connection to Bluesky was lost" if sent

      raise SP::TransientFailure.new("The connection to Bluesky was lost", delivery_state: "not_submitted")
    end

    def authorization(verb, url, token)
      return {} unless token
      return { "Authorization" => "Bearer #{token}" } unless @dpop

      { "Authorization" => "DPoP #{token}", "DPoP" => @dpop.proof(verb, url, nonce: @nonce, access_token: token) }
    end

    def error_for(response, data, sent)
      code = data["error"].to_s
      message = data["message"].to_s[0, 300]
      case response.status
      when 429
        reset = response.headers["ratelimit-reset"]&.to_i
        SP::RateLimited.new("Bluesky's rate limit was reached", scope: "account", provider_code: "RateLimitExceeded",
                                                                retry_at: reset&.positive? ? Time.at(reset).utc : nil,
                                                                delivery_state: "not_submitted")
      when 401
        SP::AuthenticationExpired.new("The Bluesky session expired", provider_code: code, delivery_state: "not_submitted")
      when 400
        if %w[ExpiredToken InvalidToken].include?(code)
          SP::AuthenticationExpired.new("The Bluesky session expired", provider_code: code, delivery_state: "not_submitted")
        elsif code == "AuthenticationRequired" || code == "AccountTakedown"
          SP::ReauthorizationRequired.new("Bluesky refused the sign-in", provider_code: code, delivery_state: "not_submitted")
        else
          SP::ValidationError.new(message.presence || "Bluesky rejected the post", provider_code: code)
        end
      when 500..599
        # After a creating request the post may exist: reconcile, never resend (04).
        if sent
          SP::UnknownOutcome.new("Bluesky had a temporary problem; the post may have been created", provider_code: code)
        else
          SP::TransientFailure.new("Bluesky had a temporary problem", provider_code: code, delivery_state: "not_submitted")
        end
      else
        SP::PermanentFailure.new(message.presence || "Bluesky refused the request", provider_code: code,
                                                                                    delivery_state: "not_submitted")
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftBluesky::Client
# ============================================================================
#
# SignalcraftBluesky::Client (this file)
#   SP
#   initialize(http, pds, dpop: nil)
#   self.for(http, credentials, base)  A client for the account's PDS that signs requests with DPoP when the
#                             account signed in with atproto OAuth (11-9).
#   self.access_token(credentials), self.refresh_token(credentials)  The session tokens under the names every
#                             addon uses; accounts saved before the rename kept them as access_jwt and refresh_jwt.
#   self.origin(host_or_url)  An https origin for a host name; a full origin is kept as given.
#   get(method, params = {}, token: nil)  Queries (GET).
#   post(method, body, token:, creates:)  Procedures (POST).
#   upload(method, bytes, content_type:, token:)  Uploads raw bytes (com.atproto.repo.uploadBlob).
#   upload_stream(method, params, size:, open:, content_type:, token:)  Streams a large upload (the video
#                             service) without holding it in memory.
#   (private)
#   call(verb, url, token:, sent:, json:, body:, content_type:, stream:, retried:)
#   authorization(verb, url, token)
#   error_for(response, data, sent)
