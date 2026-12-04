# frozen_string_literal: true

require "json"
require "time"

module SignalcraftMastodon
  # Mastodon REST calls through the host HTTP client, with provider errors
  # mapped to the host's normalized errors (02-6, Errors).
  class Client
    SP = SignalCraft::SocialPublisher
    Http = SignalCraft::HttpClient

    def self.origin(host_or_url)
      value = host_or_url.to_s.chomp("/")
      value.match?(%r{\Ahttps?://}) ? value : "https://#{value}"
    end

    def initialize(http, instance, token: nil)
      @http = http
      @base = self.class.origin(instance)
      @token = token
    end

    def get(path, params = {})
      query = params.empty? ? "" : "?#{URI.encode_www_form(params)}"
      call(:get, path + query, sent: false)
    end

    def put(path, json:)
      call(:put, path, json: json, sent: false)
    end

    # Multipart upload (POST /api/v2/media); returns [status, data].
    def upload(path, multipart:)
      call(:post, path, multipart: multipart, sent: false, with_status: true)
    end

    # `creates:` marks a request whose lost response leaves the outcome unknown.
    def post(path, json: nil, form: nil, headers: {}, creates: false)
      call(:post, path, json: json, form: form, headers: headers, sent: creates)
    end

    private

    def call(verb, path, sent:, json: nil, form: nil, multipart: nil, headers: {}, with_status: false)
      headers = headers.merge("Authorization" => "Bearer #{@token}") if @token
      options = { headers: headers, json: json, form: form }
      options[:multipart] = multipart if multipart
      response = @http.public_send(verb, "#{@base}#{path}", **options)
      data = begin
        response.body.to_s.empty? ? {} : JSON.parse(response.body)
      rescue JSON::ParserError
        {}
      end
      return(with_status ? [response.status, data] : data) if response.success?

      raise error_for(response, data, sent)
    rescue Http::ConnectionFailed
      raise SP::TransientFailure.new("The Mastodon server could not be reached", delivery_state: "not_submitted")
    rescue Http::BlockedDestination => e
      raise SP::PermanentFailure.new("This Mastodon server can't be reached from SignalCraft: #{e.message}",
                                     delivery_state: "not_submitted")
    rescue Http::Error
      raise SP::UnknownOutcome, "The connection to the Mastodon server was lost" if sent

      raise SP::TransientFailure.new("The connection to the Mastodon server was lost", delivery_state: "not_submitted")
    end

    def error_for(response, data, sent)
      message = (data["error_description"] || data["error"]).to_s[0, 300]
      case response.status
      when 401, 403
        SP::ReauthorizationRequired.new("The Mastodon server no longer accepts this sign-in",
                                        delivery_state: "not_submitted")
      when 422
        SP::ValidationError.new(message.presence || "The Mastodon server rejected the post")
      when 429
        reset = response.headers["x-ratelimit-reset"]&.then { |v| Time.iso8601(v) rescue nil }
        SP::RateLimited.new("The Mastodon server's rate limit was reached", scope: "account", retry_at: reset,
                                                                            delivery_state: "not_submitted")
      when 500..599
        # After a creating request the post may exist: reconcile, never resend (04).
        if sent
          SP::UnknownOutcome.new("The Mastodon server had a temporary problem; the post may have been created")
        else
          SP::TransientFailure.new("The Mastodon server had a temporary problem", delivery_state: "not_submitted")
        end
      else
        SP::PermanentFailure.new(message.presence || "The Mastodon server refused the request",
                                 delivery_state: "not_submitted")
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftMastodon::Client
# ============================================================================
#
# SignalcraftMastodon::Client (this file)
#   SP
#   self.origin(host_or_url)
#   initialize(http, instance, token: nil)
#   get(path, params = {})
#   put(path, json:)
#   upload(path, multipart:)  Multipart upload (POST /api/v2/media); returns [status, data].
#   post(path, json:, form:, headers:, creates:)  `creates:` marks a request whose lost response leaves the
#                             outcome unknown.
#   (private)
#   call(verb, path, sent:, json:, form:, multipart:, headers:, with_status:)
#   error_for(response, data, sent)
