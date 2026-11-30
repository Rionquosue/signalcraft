# frozen_string_literal: true

require "cgi"

module SignalcraftMastodon
  # The Mastodon social addon (design specifications/02-6; contract in 04).
  # One OAuth app per server, PKCE sign-in, statuses created with the
  # target's idempotency key, limits read from each server.
  class Addon
    SP = SignalCraft::SocialPublisher
    SCOPES = "read:statuses write:statuses write:media read:accounts"
    # Mastodon counts every link as this many characters.
    URL_LENGTH = 23
    URL = %r{https?://[^\s<>"']+}i
    DEFAULT_LIMIT = 500

    # --- Connecting ----------------------------------------------------------------

    # Called by the host the first time an account on this server connects.
    def register_app(http:, instance_host:, redirect_uri:)
      app = Client.new(http, instance_host).post("/api/v1/apps", json: {
                                                   client_name: "SignalCraft", redirect_uris: redirect_uri,
                                                   scopes: SCOPES, website: redirect_uri.sub(%r{/integrations/.*\z}, "")
                                                 })
      { "client_id" => app.fetch("client_id"), "client_secret" => app.fetch("client_secret") }
    end

    def authorization_request(context:, callback_url:, state:, pkce_challenge:)
      query = URI.encode_www_form(response_type: "code", client_id: context.client_credentials["client_id"],
                                  redirect_uri: callback_url, scope: SCOPES, state: state,
                                  code_challenge: pkce_challenge, code_challenge_method: "S256")
      SP::AuthorizationRequest.new(url: "#{Client.origin(context.instance_host)}/oauth/authorize?#{query}")
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      client = context.client_credentials
      token = Client.new(context.http, context.instance_host).post("/oauth/token", form: {
                                                                     grant_type: "authorization_code",
                                                                     code: callback_payload["code"].to_s,
                                                                     client_id: client["client_id"],
                                                                     client_secret: client["client_secret"],
                                                                     redirect_uri: callback_url,
                                                                     code_verifier: pkce_verifier, scope: SCOPES
                                                                   })
      # Mastodon access tokens do not expire; they are revoked instead.
      SP::CredentialSet.new(credentials: { "access_token" => token.fetch("access_token"),
                                           "instance" => context.instance_host },
                            expires_at: nil, scopes: token["scope"].to_s.split)
    end

    def account_identity(context:, credentials:)
      account = Client.new(context.http, credentials["instance"], token: credentials["access_token"])
                      .get("/api/v1/accounts/verify_credentials")
      SP::AccountIdentity.new(provider_account_id: account.fetch("id").to_s,
                              handle: "#{account['username']}@#{URI(Client.origin(credentials['instance'])).host}",
                              display_name: account["display_name"].presence || account["username"],
                              profile_url: account["url"], account_type: account["bot"] ? "bot" : "personal")
    end

    def revoke_credentials(context:)
      client = context.client_credentials
      Client.new(context.http, context.instance_host).post("/oauth/revoke", form: {
                                                             client_id: client["client_id"],
                                                             client_secret: client["client_secret"],
                                                             token: context.credentials["access_token"]
                                                           })
    end

    # --- Publishing ----------------------------------------------------------------

    # Per-server limits (02-6, Publishing: GET /api/v2/instance).
    def capabilities(context:)
      configuration = client(context).get("/api/v2/instance").fetch("configuration", {})
      { "max_characters" => configuration.dig("statuses", "max_characters") || DEFAULT_LIMIT,
        "max_media_attachments" => configuration.dig("statuses", "max_media_attachments") || 4 }
    end

    def validate(context:, target:, limit: nil)
      limit ||= (context.social_account.capabilities || {})["max_characters"] || DEFAULT_LIMIT
      length = self.class.length(target.text.to_s)
      raise SP::ValidationError, "This server allows #{limit} characters per post; this one has #{length}." if length > limit
      raise SP::ValidationError, "Media is not supported by this version of the Mastodon addon." if target.media.any?

      true
    end

    # Text length as Mastodon counts it: each link counts as 23 characters.
    def self.length(text)
      text.gsub(URL, "x" * URL_LENGTH).each_grapheme_cluster.count
    end

    def publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
      validate(context: context, target: target)
      settings = context.settings
      body = { status: target.text.to_s, visibility: settings["visibility"].presence || "public" }
      body[:spoiler_text] = settings["content_warning"] if settings["content_warning"].present?
      receipt = SP::PublishReceipt.new(submission_started_at: Time.now.utc, idempotency_key: idempotency_key,
                                       checkpoint: { "text" => target.text.to_s })
      begin
        # The idempotency key makes a retried request return the original post.
        status = client(context).post("/api/v1/statuses", json: body, headers: { "Idempotency-Key" => idempotency_key },
                                                          creates: true)
      rescue SP::UnknownOutcome => e
        raise SP::UnknownOutcome.new(e.message, receipt: receipt)
      end
      published(status, receipt)
    end

    # Looks for the post among the account's recent statuses by its text,
    # created after the submission started (02-6, Lost response).
    def reconcile(context:, receipt:)
      account_id = context.social_account.provider_account_id
      statuses = client(context).get("/api/v1/accounts/#{account_id}/statuses", limit: 40, exclude_replies: true)
      started = receipt.submission_started_at && Time.parse(receipt.submission_started_at.to_s) - 60
      text = receipt.checkpoint && receipt.checkpoint["text"]
      return SP::ReconcileResult.new(status: "unknown", receipt: receipt) unless text

      found = statuses.find do |status|
        created = Time.parse(status["created_at"].to_s) rescue nil
        created && (started.nil? || created >= started) && plain(status["content"]) == plain(text)
      end
      return published(found, receipt, as: SP::ReconcileResult) if found

      SP::ReconcileResult.new(status: "definitively_not_published", receipt: receipt)
    end

    private

    def client(context)
      credentials = context.credentials
      Client.new(context.http, credentials["instance"], token: credentials["access_token"])
    end

    def published(status, receipt, as: SP::PublishResult)
      as.new(status: "published", remote_post_id: status.fetch("id").to_s, remote_url: status["url"],
             published_at: Time.now.utc, receipt: receipt)
    end

    # Status content comes back as HTML; compare text only.
    def plain(html)
      html.to_s.gsub(%r{<br\s*/?>|</p><p>}, "\n").gsub(/<[^>]+>/, "").then { |t| CGI.unescapeHTML(t) }.strip
    end
  end
end
