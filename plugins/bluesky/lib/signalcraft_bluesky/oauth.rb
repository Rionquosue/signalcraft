# frozen_string_literal: true

require "json"
require "uri"

module SignalcraftBluesky
  # atproto OAuth for Bluesky (design specifications/11-9, 02-5): resolve the
  # handle to its DID, PDS and authorization server, send a pushed
  # authorization request with PKCE and DPoP, exchange the code for
  # DPoP-bound tokens, and refresh them. The DPoP key is generated per
  # sign-in and kept, encrypted, with the account's credentials.
  # Verify the scopes and metadata fields against Bluesky at implementation.
  class OAuth
    SP = SignalCraft::SocialPublisher
    SCOPE = "atproto transition:generic"
    PLC_DIRECTORY = "https://plc.directory"

    class << self
      attr_writer :plc_directory

      def plc_directory = @plc_directory || PLC_DIRECTORY

      def client_id(base_url) = "#{base_url}/integrations/bluesky/client-metadata.json"

      # The public client metadata document (served by the host).
      def client_metadata(base_url)
        {
          "client_id" => client_id(base_url), "client_name" => "SignalCraft", "client_uri" => base_url,
          "redirect_uris" => ["#{base_url}/integrations/bluesky/callback"],
          "grant_types" => %w[authorization_code refresh_token], "response_types" => ["code"], "scope" => SCOPE,
          "application_type" => "web", "token_endpoint_auth_method" => "none", "dpop_bound_access_tokens" => true
        }
      end
    end

    def initialize(http)
      @http = http
    end

    def authorization_request(context, callback_url, state, pkce_challenge)
      handle = context.login_hint.to_s.strip.delete_prefix("@").downcase
      raise SP::ValidationError, "Enter your Bluesky handle, for example yourname.bsky.social." if handle.empty?

      did = Client.new(@http, context.instance_host).get("com.atproto.identity.resolveHandle", { handle: handle })["did"]
      raise SP::ValidationError, "Bluesky doesn't know the handle #{handle}." unless did

      pds = pds_for(did)
      issuer = Array(get_json("#{pds}/.well-known/oauth-protected-resource")["authorization_servers"]).first
      raise SP::PermanentFailure, "This Bluesky server doesn't offer OAuth sign-in." unless issuer

      server = get_json("#{issuer.chomp('/')}/.well-known/oauth-authorization-server")
      base = SignalCraft.settings.public_base_url.to_s.chomp("/")
      dpop = Dpop.generate
      par, nonce = dpop_form(dpop, server.fetch("pushed_authorization_request_endpoint"), nil, {
        client_id: self.class.client_id(base), response_type: "code", redirect_uri: callback_url, scope: SCOPE,
        state: state, code_challenge: pkce_challenge, code_challenge_method: "S256", login_hint: handle
      })
      url = "#{server.fetch('authorization_endpoint')}?" +
            URI.encode_www_form(client_id: self.class.client_id(base), request_uri: par.fetch("request_uri"))
      SP::AuthorizationRequest.new(url: url, state: {
        "dpop_jwk" => dpop.private_jwk, "issuer" => server["issuer"] || issuer, "token_endpoint" => server.fetch("token_endpoint"),
        "did" => did, "handle" => handle, "pds" => pds, "nonce" => nonce
      })
    end

    def exchange(context, payload, callback_url, verifier)
      state = context.oauth_state
      if payload["iss"].present? && payload["iss"] != state["issuer"]
        raise SP::ReauthorizationRequired, "The sign-in came back from an unexpected server."
      end

      dpop = Dpop.from_jwk(state["dpop_jwk"])
      base = SignalCraft.settings.public_base_url.to_s.chomp("/")
      tokens, nonce = dpop_form(dpop, state["token_endpoint"], state["nonce"], {
        grant_type: "authorization_code", code: payload["code"].to_s, redirect_uri: callback_url,
        code_verifier: verifier.to_s, client_id: self.class.client_id(base)
      })
      unless tokens["sub"] == state["did"] && tokens["scope"].to_s.split.include?("atproto")
        raise SP::ReauthorizationRequired, "Bluesky signed in a different account than the handle given."
      end

      credential_set(tokens, state.merge("client_id" => self.class.client_id(base), "nonce" => nonce))
    end

    def refresh(credentials)
      dpop = Dpop.from_jwk(credentials["dpop_jwk"])
      tokens, nonce = dpop_form(dpop, credentials["token_endpoint"], credentials["as_nonce"], {
        grant_type: "refresh_token", refresh_token: credentials["refresh_jwt"].to_s, client_id: credentials["client_id"]
      })
      raise SP::ReauthorizationRequired, "Bluesky signed in a different account." unless tokens["sub"] == credentials["did"]

      credential_set(tokens, credentials.merge("nonce" => nonce))
    end

    private

    def credential_set(tokens, state)
      SP::CredentialSet.new(
        credentials: {
          "auth" => "oauth", "did" => state["did"], "handle" => state["handle"], "pds" => state["pds"],
          "access_jwt" => tokens.fetch("access_token"), "refresh_jwt" => tokens["refresh_token"],
          "dpop_jwk" => state["dpop_jwk"], "token_endpoint" => state["token_endpoint"], "issuer" => state["issuer"],
          "client_id" => state["client_id"], "as_nonce" => state["nonce"]
        },
        expires_at: tokens["expires_in"] && Time.now.utc + tokens["expires_in"].to_i, scopes: tokens["scope"].to_s.split
      )
    end

    # The PDS from the DID document (did:plc from the PLC directory, did:web from the domain).
    def pds_for(did)
      doc = if did.start_with?("did:plc:")
              get_json("#{self.class.plc_directory}/#{did}")
            elsif did.start_with?("did:web:")
              get_json("https://#{did.delete_prefix('did:web:')}/.well-known/did.json")
            else
              raise SP::ValidationError, "This Bluesky account's identity type isn't supported."
            end
      endpoint = Array(doc["service"]).find { |service| service["id"].to_s.end_with?("#atproto_pds") }&.dig("serviceEndpoint")
      raise SP::PermanentFailure, "This Bluesky account has no PDS listed." unless endpoint

      endpoint.chomp("/")
    end

    def get_json(url)
      response = @http.get(url)
      raise SP::TransientFailure.new("Bluesky answered #{response.status}.", delivery_state: "not_submitted") unless response.success?

      JSON.parse(response.body.to_s)
    rescue JSON::ParserError, SignalCraft::HttpClient::Error
      raise SP::TransientFailure.new("Bluesky could not be read.", delivery_state: "not_submitted")
    end

    # A form POST with a DPoP proof; repeats once with the server's nonce
    # when it asks for one. Returns [response JSON, latest nonce].
    def dpop_form(dpop, url, nonce, form)
      2.times do
        response = @http.post(url, form: form, headers: { "DPoP" => dpop.proof("POST", url, nonce: nonce) })
        data = JSON.parse(response.body.to_s.presence || "{}") rescue {}
        fresh = response.headers["dpop-nonce"]
        if response.status == 400 && data["error"] == "use_dpop_nonce" && fresh && fresh != nonce
          nonce = fresh
          next
        end
        return [data, fresh || nonce] if response.success?
        raise SP::ReauthorizationRequired, "Bluesky no longer accepts this sign-in." if %w[invalid_grant invalid_client].include?(data["error"])

        raise SP::PermanentFailure.new("Bluesky refused the sign-in (#{data['error'] || response.status}).", delivery_state: "not_submitted")
      end
      raise SP::TransientFailure.new("Bluesky kept asking for a new DPoP nonce.", delivery_state: "not_submitted")
    rescue SignalCraft::HttpClient::Error
      raise SP::TransientFailure.new("Bluesky could not be reached.", delivery_state: "not_submitted")
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftBluesky::OAuth
# ============================================================================
#
# SignalcraftBluesky::OAuth (this file)
#   SP
#   SCOPE
#   PLC_DIRECTORY
#   plc_directory (writers)
#   self.plc_directory
#   self.client_id(base_url)
#   self.client_metadata(base_url)  The public client metadata document (served by the host).
#   initialize(http)
#   authorization_request(context, callback_url, state, pkce_challenge)
#   exchange(context, payload, callback_url, verifier)
#   refresh(credentials)
#   (private)
#   credential_set(tokens, state)
#   pds_for(did)              The PDS from the DID document (did:plc from the PLC directory, did:web from the
#                             domain).
#   get_json(url)
#   dpop_form(dpop, url, nonce, form)  A form POST with a DPoP proof; repeats once with the server's nonce when
#                             it asks for one.
