# frozen_string_literal: true

require "json"
require "time"

module SignalcraftInstagram
  # Instagram Graph API calls through the host HTTP client, with provider errors mapped
  # to the host's normalized errors (02-1, Errors).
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
      raise SP::TransientFailure.new("Instagram could not be reached", delivery_state: "not_submitted")
    rescue Http::BlockedDestination => e
      raise SP::PermanentFailure.new("Instagram can't be reached from SignalCraft: #{e.message}", delivery_state: "not_submitted")
    rescue Http::Error
      raise SP::UnknownOutcome, "The connection to Instagram was lost" if sent

      raise SP::TransientFailure.new("The connection to Instagram was lost", delivery_state: "not_submitted")
    end

    # Meta errors: { "error": { "message", "code", "error_subcode" } }.
    def error_for(response, data, sent)
      error = data["error"].is_a?(Hash) ? data["error"] : {}
      code = error["code"].to_i
      message = error["message"].to_s[0, 300]
      case code
      when 190 then SP::AuthenticationExpired.new("The Instagram sign-in expired", provider_code: code.to_s, delivery_state: "not_submitted")
      when 10, 200..299 then SP::ReauthorizationRequired.new(message.presence || "Instagram withdrew a permission", provider_code: code.to_s)
      when 4, 17, 32, 613
        SP::RateLimited.new("Instagram's rate limit was reached", scope: "account", provider_code: code.to_s,
                                                                  retry_at: Time.now.utc + 3600, delivery_state: "not_submitted")
      else
        if response.status >= 500
          SP::TransientFailure.new("Instagram had a temporary problem", delivery_state: sent ? "unknown" : "not_submitted")
        elsif response.status == 400 && data["error_type"] == "OAuthException"
          SP::ReauthorizationRequired.new(data["error_message"].to_s.presence || "Instagram did not accept the sign-in")
        else
          SP::ValidationError.new(message.presence || "Instagram rejected the post", provider_code: code.to_s)
        end
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftInstagram::Client
# ============================================================================
#
# SignalcraftInstagram::Client (this file)
#   SP
#   self.origin(host_or_url)
#   initialize(http, api_host, token: nil)
#   get(path, params = {})
#   post(path, json:, form:, multipart:, headers:, creates:)
#   (private)
#   call(verb, path, sent:, json:, form:, multipart:, headers:)
#   error_for(response, data, sent)  Meta errors: { "error": { "message", "code", "error_subcode" } }.
