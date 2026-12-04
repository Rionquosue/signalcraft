# frozen_string_literal: true

require "json"
require "time"

module SignalcraftX
  # X API v2 calls through the host HTTP client, with provider errors mapped
  # to the host's normalized errors (02-4, Errors).
  class Client
    SP = SignalCraft::SocialPublisher
    Http = SignalCraft::HttpClient

    def self.origin(host_or_url)
      value = host_or_url.to_s.chomp("/")
      value.match?(%r{\Ahttps?://}) ? value : "https://#{value}"
    end

    def initialize(http, api_host, token: nil)
      @http = http
      @base = self.class.origin(api_host)
      @token = token
    end

    def get(path, params = {})
      call(:get, params.empty? ? path : "#{path}?#{URI.encode_www_form(params)}", sent: false)
    end

    def post(path, json: nil, form: nil, multipart: nil, headers: {}, creates: false)
      call(:post, path, json: json, form: form, multipart: multipart, headers: headers, sent: creates)
    end

    private

    def call(verb, path, sent:, json: nil, form: nil, multipart: nil, headers: {})
      headers = headers.merge("Authorization" => "Bearer #{@token}") if @token
      options = { headers: headers, json: json, form: form }
      options[:multipart] = multipart if multipart
      response = @http.public_send(verb, "#{@base}#{path}", **options)
      data = begin
        response.body.to_s.empty? ? {} : JSON.parse(response.body)
      rescue JSON::ParserError
        {}
      end
      return data if response.success?

      raise error_for(response, data, sent)
    rescue Http::ConnectionFailed
      raise SP::TransientFailure.new("X could not be reached", delivery_state: "not_submitted")
    rescue Http::BlockedDestination => e
      raise SP::PermanentFailure.new("X can't be reached from SignalCraft: #{e.message}", delivery_state: "not_submitted")
    rescue Http::Error
      raise SP::UnknownOutcome, "The connection to X was lost" if sent

      raise SP::TransientFailure.new("The connection to X was lost", delivery_state: "not_submitted")
    end

    def error_for(response, data, sent)
      detail = (data["detail"] || data.dig("errors", 0, "message") || data["error_description"] || data["error"]).to_s[0, 300]
      case response.status
      when 400 then data["error"] == "invalid_grant" ? SP::ReauthorizationRequired.new("X no longer accepts this sign-in") : SP::ValidationError.new(detail.presence || "X rejected the post")
      when 401 then SP::AuthenticationExpired.new("The X sign-in expired", delivery_state: "not_submitted")
      when 403 then SP::ValidationError.new(detail.presence || "X refused the post")
      when 429
        reset = response.headers["x-rate-limit-reset"].to_i
        SP::RateLimited.new("X's rate limit was reached", scope: "account", retry_at: reset.positive? ? Time.at(reset).utc : nil,
                                                          delivery_state: "not_submitted")
      when 500..599
        # After a creating request the post may exist: reconcile, never resend (04).
        if sent
          SP::UnknownOutcome.new("X had a temporary problem; the post may have been created")
        else
          SP::TransientFailure.new("X had a temporary problem", delivery_state: "not_submitted")
        end
      else SP::PermanentFailure.new(detail.presence || "X refused the request", delivery_state: "not_submitted")
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftX::Client
# ============================================================================
#
# SignalcraftX::Client (this file)
#   SP
#   self.origin(host_or_url)
#   initialize(http, api_host, token: nil)
#   get(path, params = {})
#   post(path, json:, form:, multipart:, headers:, creates:)
#   (private)
#   call(verb, path, sent:, json:, form:, multipart:, headers:)
#   error_for(response, data, sent)
