# frozen_string_literal: true

module Publishing
  # Per-invocation context handed to an addon (design specifications/04,
  # Context services). Built fresh for each call; never global.
  class Context
    include AddonEndpoints::Access

    # Checkpoints for one publish attempt, encrypted at rest.
    class Checkpoints
      def initialize(attempt)
        @attempt = attempt
      end

      # This attempt's checkpoint, or else the one left by the previous
      # attempt of the same intent when that attempt sent nothing, so a
      # retried resumable upload continues instead of starting over.
      def load
        return @attempt.plugin_checkpoint.payload if @attempt.plugin_checkpoint

        previous = @attempt.publish_intent.publish_attempts.where(delivery_state: "not_submitted")
                           .where("attempt_number < ?", @attempt.attempt_number).order(attempt_number: :desc).first
        previous&.plugin_checkpoint&.payload
      end

      def save!(data, schema_version: 1)
        record = @attempt.plugin_checkpoint || @attempt.build_plugin_checkpoint(plugin_id: @attempt.plugin_id)
        record.update!(data: JSON.generate(data), schema_version: schema_version, updated_at: Time.current)
      end
    end

    attr_reader :attempt, :social_account, :checkpoints, :settings

    def initialize(attempt)
      @attempt = attempt
      @social_account = attempt.post_target.social_account
      @checkpoints = Checkpoints.new(attempt)
      workspace_settings = WorkspacePlugin.find_by(workspace_id: @social_account.workspace_id,
                                                   plugin_id: @social_account.plugin_id)&.resolved_settings || {}
      # This post's own options win over the workspace's (11-2).
      @settings = TargetOptions.merge(workspace_settings, @social_account.plugin,
                                      (attempt.snapshot || {})["provider_options"])
    end

    # Decrypted only here, inside the addon call that needs them.
    def credentials
      JSON.parse(social_account.credentials.to_s)
    rescue JSON::ParserError
      {}
    end

    def endpoint_plugin_id = social_account.plugin_id
    def endpoint_instance_host = social_account.plugin_app_registration&.instance_host

    # Validated media of this account's workspace (04, Context services).
    def media_input(asset_id)
      asset = MediaAsset.find_by!(id: asset_id, workspace_id: social_account.workspace_id, state: "ready")
      MediaPreparation.input(asset)
    end

    # A temporary public URL a provider can fetch the asset from (04, Context
    # services). Unavailable when the server has no public media origin.
    def media_signed_url(asset_id, expires_in: nil)
      raise SignalCraft::SocialPublisher::UnsupportedCapability, "This server has no public media origin." unless SignedMediaUrl.available?

      asset = MediaAsset.find_by!(id: asset_id, workspace_id: social_account.workspace_id, state: "ready")
      SignedMediaUrl.issue!(asset, publish_attempt: @attempt, expires_in: expires_in)
    end

    # The host HTTP client: deadlines, TLS verification and blocked private
    # destinations (04, Context services).
    def http
      @http ||= ProviderRateLimit.client(social_account.plugin_id, account_id: social_account.id,
                                                                   app_id: social_account.plugin_app_registration_id)
    end
  end
end

#
# ============================================================================
# GLOSSARY: Publishing::Context
# ============================================================================
#
# Publishing::Context (this file)
#   attempt, social_account, checkpoints, settings (readers)
#   initialize(attempt)
#   credentials               Decrypted only here, inside the addon call that needs them.
#   media_input(asset_id)     Validated media of this account's workspace (04, Context services).
#   media_signed_url(asset_id, expires_in: nil)  A temporary public URL a provider can fetch the asset from (04,
#                             Context services).
#   http                      The host HTTP client: deadlines, TLS verification and blocked private destinations
#                             (04, Context services), with the addon's rate limits (ProviderRateLimit).
#   endpoint_plugin_id, endpoint_instance_host  Which addon and server `endpoint(name)` resolves for
#                             (AddonEndpoints::Access).
#
# Publishing::Context::Checkpoints
#   initialize(attempt)
#   load                      This attempt's checkpoint, or else the one left by the previous attempt of the
#                             same intent when that attempt sent nothing, so a retried resumable upload
#                             continues instead of starting over.
#   save!(data, schema_version: 1)
