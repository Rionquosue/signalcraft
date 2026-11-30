# frozen_string_literal: true

module SignalcraftBluesky
  # The Bluesky social addon (design specifications/02-5; contract in 04).
  #
  # Signs in with an app password: the app password is stored encrypted by
  # the host and used only to start a new session when the refresh token is
  # no longer accepted; publishing uses the short-lived session tokens.
  # Posts are app.bsky.feed.post records; the record key is the remote ID.
  class Addon
    SP = SignalCraft::SocialPublisher
    COLLECTION = "app.bsky.feed.post"
    # How far back reconciliation looks for a post whose response was lost.
    RECONCILE_WINDOW = 50

    # --- Connecting ----------------------------------------------------------------

    def credential_form(context:)
      [
        SP::CredentialField.new(key: "identifier", label: "Handle or email", type: "string", required: true,
                                help: "For example yourname.bsky.social"),
        SP::CredentialField.new(key: "app_password", label: "App password", type: "secret", required: true,
                                help: "Create one in Bluesky under Settings → Privacy and security → App passwords.")
      ]
    end

    def exchange_authorization(context:, callback_payload:, callback_url:, pkce_verifier:)
      identifier = callback_payload["identifier"].to_s.strip.delete_prefix("@")
      app_password = callback_payload["app_password"].to_s.strip
      session = Client.new(context.http, context.instance_host)
                      .post("com.atproto.server.createSession", { identifier: identifier, password: app_password })
      credential_set(session, identifier: identifier, app_password: app_password, entryway: context.instance_host)
    rescue SP::AuthenticationExpired, SP::ValidationError, SP::PermanentFailure
      raise SP::ReauthorizationRequired, "Bluesky did not accept that handle and app password."
    end

    def account_identity(context:, credentials:)
      profile = Client.new(context.http, credentials["pds"])
                      .get("app.bsky.actor.getProfile", { actor: credentials["did"] }, token: credentials["access_jwt"])
      SP::AccountIdentity.new(provider_account_id: credentials["did"], handle: profile["handle"] || credentials["handle"],
                              display_name: profile["displayName"].presence || profile["handle"] || credentials["handle"],
                              profile_url: "https://bsky.app/profile/#{profile['handle'] || credentials['did']}",
                              account_type: "personal")
    end

    # Refreshes the session; when the refresh token is no longer accepted,
    # starts a new session with the stored app password. Never retried here
    # (04, Credential refresh).
    def refresh_credentials(context:)
      credentials = context.credentials
      client = Client.new(context.http, credentials["pds"])
      session = client.post("com.atproto.server.refreshSession", nil, token: credentials["refresh_jwt"])
      credential_set(session, identifier: credentials["identifier"], app_password: credentials["app_password"],
                              entryway: credentials["entryway"])
    rescue SP::AuthenticationExpired, SP::ValidationError
      raise SP::ReauthorizationRequired, "The Bluesky sign-in expired." if credentials["app_password"].to_s.empty?

      begin
        session = Client.new(context.http, credentials["entryway"] || credentials["pds"]).post(
          "com.atproto.server.createSession", { identifier: credentials["identifier"], password: credentials["app_password"] }
        )
      rescue SP::AuthenticationExpired, SP::ValidationError, SP::PermanentFailure
        raise SP::ReauthorizationRequired, "Bluesky no longer accepts the saved app password."
      end
      credential_set(session, identifier: credentials["identifier"], app_password: credentials["app_password"],
                              entryway: credentials["entryway"])
    end

    def revoke_credentials(context:)
      credentials = context.credentials
      Client.new(context.http, credentials["pds"])
            .post("com.atproto.server.deleteSession", nil, token: credentials["refresh_jwt"])
    end

    # --- Publishing ----------------------------------------------------------------

    def capabilities(context:) = {}

    def validate(context:, target:)
      problems = Text.problems(target.text.to_s)
      raise SP::ValidationError, problems.join(" ") if problems.any?
      raise SP::ValidationError, "Media is not supported by this version of the Bluesky addon." if target.media.any?

      true
    end

    def publish(context:, target:, media_handles:, idempotency_key:, checkpoint:)
      validate(context: context, target: target)
      credentials = context.credentials
      created_at = (checkpoint && checkpoint["created_at"]) || Time.now.utc.iso8601(3)
      # Saved before sending so a lost response can be reconciled against it.
      context.checkpoints.save!({ "created_at" => created_at })
      record = { "$type" => COLLECTION, "text" => target.text.to_s, "createdAt" => created_at }
      facets = Text.link_facets(target.text.to_s)
      record["facets"] = facets if facets.any?

      started = Time.now.utc
      receipt = SP::PublishReceipt.new(submission_started_at: started, idempotency_key: idempotency_key,
                                       checkpoint: { "created_at" => created_at, "did" => credentials["did"] })
      begin
        created = Client.new(context.http, credentials["pds"]).post(
          "com.atproto.repo.createRecord", { repo: credentials["did"], collection: COLLECTION, record: record },
          token: credentials["access_jwt"], creates: true
        )
      rescue SP::UnknownOutcome => e
        raise SP::UnknownOutcome.new(e.message, receipt: receipt)
      end
      published(created["uri"], credentials, receipt)
    end

    # Looks for the record among the account's recent posts by its exact
    # creation time and text (02-5, Lost response).
    def reconcile(context:, receipt:)
      credentials = context.credentials
      created_at = receipt.checkpoint && receipt.checkpoint["created_at"]
      return SP::ReconcileResult.new(status: "unknown") unless created_at

      listed = Client.new(context.http, credentials["pds"]).get(
        "com.atproto.repo.listRecords", { repo: credentials["did"], collection: COLLECTION, limit: RECONCILE_WINDOW },
        token: credentials["access_jwt"]
      )
      found = Array(listed["records"]).find { |item| item.dig("value", "createdAt") == created_at }
      return published(found["uri"], credentials, receipt, as: SP::ReconcileResult) if found

      SP::ReconcileResult.new(status: "definitively_not_published", receipt: receipt)
    end

    private

    def published(uri, credentials, receipt, as: SP::PublishResult)
      rkey = uri.to_s.split("/").last
      as.new(status: "published", remote_post_id: rkey, receipt: receipt, published_at: Time.now.utc,
             remote_url: "https://bsky.app/profile/#{credentials['handle'] || credentials['did']}/post/#{rkey}")
    end

    def credential_set(session, identifier:, app_password:, entryway:)
      pds = session.dig("didDoc", "service")&.find { |s| s["id"].to_s.end_with?("#atproto_pds") }&.dig("serviceEndpoint")
      SP::CredentialSet.new(
        credentials: {
          "did" => session["did"], "handle" => session["handle"], "access_jwt" => session["accessJwt"],
          "refresh_jwt" => session["refreshJwt"], "pds" => Client.origin(pds || entryway),
          "entryway" => entryway, "identifier" => identifier, "app_password" => app_password
        },
        expires_at: token_expiry(session["accessJwt"]), scopes: []
      )
    end

    # The access token's exp claim; JWTs are not verified here, only read.
    def token_expiry(jwt)
      payload = JSON.parse(Base64.urlsafe_decode64(jwt.to_s.split(".")[1].to_s))
      payload["exp"] && Time.at(payload["exp"]).utc
    rescue ArgumentError, JSON::ParserError
      nil
    end
  end
end
