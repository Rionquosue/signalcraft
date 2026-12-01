# frozen_string_literal: true

module SignalCraft
  # Types shared between the host and social addons for publishing
  # (design specifications/04, Social addon DTO definitions and Normalized
  # errors and retry policy). Addons return these from `publish` and
  # `reconcile`, or raise one of the errors below.
  module SocialPublisher
    DELIVERY_STATES = %w[not_submitted submitted unknown].freeze
    PUBLISH_STATUSES = %w[published pending unknown].freeze
    RECONCILE_STATUSES = %w[published pending definitively_not_published unknown].freeze

    # What the host sends. Built by the host from a claimed target; frozen.
    TargetSnapshot = Struct.new(
      :target_id, :revision, :workspace_id, :social_account_id, :text, :media, :provider_options,
      :content_hash, keyword_init: true
    )

    # `checkpoint` is addon JSON (Hash) to persist for resuming; nil if none.
    PublishReceipt = Struct.new(
      :attempt_id, :submission_started_at, :remote_request_id, :remote_post_id, :checkpoint,
      :idempotency_key, keyword_init: true
    )

    PublishResult = Struct.new(:status, :receipt, :next_poll_at, :published_at, :remote_post_id, :remote_url,
                               keyword_init: true) do
      def self.published(remote_post_id: nil, remote_url: nil, published_at: nil, receipt: nil)
        new(status: "published", remote_post_id: remote_post_id, remote_url: remote_url,
            published_at: published_at, receipt: receipt)
      end

      def self.pending(next_poll_at:, receipt: nil)
        new(status: "pending", next_poll_at: next_poll_at, receipt: receipt)
      end

      def self.unknown(receipt: nil)
        new(status: "unknown", receipt: receipt)
      end
    end

    ReconcileResult = Struct.new(:status, :receipt, :next_poll_at, :published_at, :remote_post_id, :remote_url,
                                 keyword_init: true)

    # --- Connecting accounts (04, OAuth, webhooks and lifecycle) ---------------

    # Where to send the user to sign in to the provider. `state` is the
    # addon's JSON-compatible Hash to get back in the callback (stored
    # encrypted by the host), or nil.
    AuthorizationRequest = Struct.new(:url, :state, keyword_init: true)

    # What the host stores, encrypted. `credentials` is a JSON-compatible
    # Hash; `expires_at` is when it needs refreshing (nil if it never does).
    CredentialSet = Struct.new(:credentials, :expires_at, :scopes, keyword_init: true)

    # The provider account the credentials belong to.
    AccountIdentity = Struct.new(:provider_account_id, :display_name, :handle, :profile_url, :account_type,
                                 keyword_init: true)

    # --- Media (04, MediaInput and MediaResult) ----------------------------------

    # One validated asset to prepare. `open(offset:)` streams its bytes from
    # the host without a local file; `read(limit:)` returns them whole for
    # small files and raises when the asset is larger than `limit`.
    MediaInput = Struct.new(:asset_id, :content_type, :byte_size, :sha256, :media_kind, :width, :height,
                            :duration_seconds, :protection_declared, :alt_text, :opener, keyword_init: true) do
      def open(offset: 0) = opener.call(offset)

      def read(limit:)
        raise ValidationError, "This file is too large for the provider." if byte_size > limit

        open.to_a.join.b
      end
    end

    # `remote_handle` is the provider's JSON-compatible reference to the
    # uploaded media. Pending results are polled again at next_poll_at with
    # their checkpoint.
    MediaResult = Struct.new(:status, :remote_handle, :expires_at, :checkpoint, :next_poll_at, keyword_init: true) do
      def self.ready(remote_handle, expires_at: nil) = new(status: "ready", remote_handle: remote_handle, expires_at: expires_at)

      def self.pending(checkpoint:, next_poll_at:) = new(status: "pending", checkpoint: checkpoint, next_poll_at: next_poll_at)

      def ready? = status == "ready"
    end

    # --- Metrics (04, Post metrics contract; 09) ------------------------------------

    METRIC_KEYS = %w[views impressions reach likes replies reposts quotes shares saves link_clicks
                     avg_watch_seconds total_watch_seconds].freeze

    # One published post to fetch metrics for.
    PublishedPost = Struct.new(:remote_post_id, :published_at, :target_id, keyword_init: true)

    # `key` is normalized (METRIC_KEYS); `provider_name` is the provider's own name.
    MetricValue = Struct.new(:key, :value, :provider_name, :as_of, keyword_init: true)

    # `posts`: remote_post_id => [MetricValue]; `unavailable`: remote_post_id =>
    # reason when the provider no longer returns data; `cost_micros` for paid reads.
    MetricsResult = Struct.new(:posts, :unavailable, :cost_micros, keyword_init: true)

    # --- Commerce (04, Commerce addon contract) --------------------------------------
    # Amounts are integers in the currency's minor unit. Buyer details are
    # kept by the host as customers (11-12).

    StoreIdentity = Struct.new(:provider_store_id, :display_name, :store_url, keyword_init: true)
    Product = Struct.new(:provider_product_id, :name, :url, :currency, :list_price_minor, :active, keyword_init: true)
    # `state` is the addon's new import state (cursors), saved by the host.
    ProductPage = Struct.new(:products, :next_cursor, keyword_init: true)
    OrderItem = Struct.new(:provider_product_id, :quantity, :gross_minor, :license_key, keyword_init: true)
    # The buyer as the store reports them (11-12); any field may be nil.
    Customer = Struct.new(:provider_customer_id, :email, :name, :username, keyword_init: true)
    # `responses`: the buyer's checkout answers, as [{ "label" =>, "answer" => }].
    Order = Struct.new(:provider_order_id, :ordered_at, :status, :currency, :gross_minor, :fee_minor, :refunded_minor,
                       :codes, :items, :customer, :responses, keyword_init: true)
    # `problems`: provider order IDs skipped with a reason (for example an
    # unparseable price), shown to the owner as import problems.
    OrderPage = Struct.new(:orders, :next_cursor, :state, :problems, keyword_init: true)
    AttributionCode = Struct.new(:provider_code_id, :code, :kind, :terms_summary, keyword_init: true)

    # One field of a declarative credential form (app password, API key).
    # `type` is "string" or "secret"; secrets are never shown again.
    CredentialField = Struct.new(:key, :label, :type, :help, :required, keyword_init: true)

    # Base for every normalized addon error. `safe_message` may be shown to
    # users; it never contains credentials or raw provider bodies.
    class Error < StandardError
      attr_reader :safe_message, :provider_code, :retry_at, :delivery_state

      def initialize(safe_message = nil, provider_code: nil, retry_at: nil, delivery_state: "unknown")
        @safe_message = safe_message
        @provider_code = provider_code
        @retry_at = retry_at
        @delivery_state = DELIVERY_STATES.include?(delivery_state.to_s) ? delivery_state.to_s : "unknown"
        super(safe_message || error_class)
      end

      def error_class
        self.class.name.split("::").last
      end

      # Media preparation happens before anything is sent.
      def not_submitted!
        @delivery_state = "not_submitted"
        self
      end
    end

    # The content can't be published as it is; nothing was sent.
    class ValidationError < Error
      def initialize(safe_message = nil, **options)
        super(safe_message, delivery_state: "not_submitted", **options)
      end
    end

    class AuthenticationExpired < Error; end
    class ReauthorizationRequired < Error; end
    class PermanentFailure < Error; end
    class UnsupportedCapability < Error; end
    class UnsupportedCheckpointVersion < Error; end

    # The provider asked to wait; `scope` says whether the limit is per account,
    # provider or provider app.
    class RateLimited < Error
      SCOPES = %w[account provider provider_app].freeze
      attr_reader :scope

      def initialize(safe_message = nil, scope: "account", **options)
        @scope = SCOPES.include?(scope.to_s) ? scope.to_s : "account"
        super(safe_message, **options)
      end
    end

    # Retry only when delivery_state is "not_submitted".
    class TransientFailure < Error; end

    # The request may have reached the provider. Never resend; reconcile.
    class UnknownOutcome < Error
      attr_reader :receipt

      def initialize(safe_message = nil, receipt: nil, **options)
        @receipt = receipt
        super(safe_message, **options)
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalCraft::SocialPublisher
# ============================================================================
#
# SignalCraft::SocialPublisher (this file)
#   DELIVERY_STATES
#   PUBLISH_STATUSES
#   RECONCILE_STATUSES
#   TargetSnapshot (target_id, revision, workspace_id, social_account_id, text, media, provider_options,
#      content_hash)
#                             What the host sends.
#   PublishReceipt (attempt_id, submission_started_at, remote_request_id, remote_post_id, checkpoint,
#      idempotency_key)
#                             `checkpoint` is addon JSON (Hash) to persist for resuming; nil if none.
#   PublishResult (status, receipt, next_poll_at, published_at, remote_post_id, remote_url)
#   self.published(remote_post_id:, remote_url:, published_at:, receipt:)
#   self.pending(next_poll_at:, receipt: nil)
#   self.unknown(receipt: nil)
#   ReconcileResult (status, receipt, next_poll_at, published_at, remote_post_id, remote_url)
#   AuthorizationRequest (url, state)  Where to send the user to sign in to the provider.
#   CredentialSet (credentials, expires_at, scopes)  What the host stores, encrypted.
#   AccountIdentity (provider_account_id, display_name, handle, profile_url, account_type)  The provider account
#                             the credentials belong to.
#   MediaInput (asset_id, content_type, byte_size, sha256, media_kind, width, height, duration_seconds,
#      protection_declared, alt_text, opener)
#                             One validated asset to prepare.
#   open(offset: 0)
#   read(limit:)
#   MediaResult (status, remote_handle, expires_at, checkpoint, next_poll_at)  `remote_handle` is the provider's
#                             JSON-compatible reference to the uploaded media.
#   self.ready(remote_handle, expires_at: nil)
#   self.pending(checkpoint:, next_poll_at:)
#   ready?
#   METRIC_KEYS
#   PublishedPost (remote_post_id, published_at, target_id)  One published post to fetch metrics for.
#   MetricValue (key, value, provider_name, as_of)  `key` is normalized (METRIC_KEYS); `provider_name` is the
#                             provider's own name.
#   MetricsResult (posts, unavailable, cost_micros)  `posts`: remote_post_id => [MetricValue]; `unavailable`:
#                             remote_post_id => reason when the provider no longer returns data; `cost_micros`
#                             for paid reads.
#   StoreIdentity (provider_store_id, display_name, store_url)
#   Product (provider_product_id, name, url, currency, list_price_minor, active)
#   ProductPage (products, next_cursor)  `state` is the addon's new import state (cursors), saved by the host.
#   OrderItem (provider_product_id, quantity, gross_minor, license_key)
#   Customer (provider_customer_id, email, name, username)  The buyer as the store reports them (11-12); any
#                             field may be nil.
#   Order (provider_order_id, ordered_at, status, currency, gross_minor, fee_minor, refunded_minor, codes,
#      items, customer, responses)  `responses`: the buyer's checkout answers, as [{ "label" =>, "answer" => }].
#   OrderPage (orders, next_cursor, state, problems)  `problems`: provider order IDs skipped with a reason (for
#                             example an unparseable price), shown to the owner as import problems.
#   AttributionCode (provider_code_id, code, kind, terms_summary)
#   CredentialField (key, label, type, help, required)  One field of a declarative credential form (app
#                             password, API key).
#
# SignalCraft::SocialPublisher::Error
#   safe_message, provider_code, retry_at, delivery_state (readers)
#   initialize(safe_message, provider_code:, retry_at:, delivery_state:)
#   error_class
#   not_submitted!            Media preparation happens before anything is sent.
#
# SignalCraft::SocialPublisher::ValidationError
#   initialize(safe_message = nil, **options)
#
# SignalCraft::SocialPublisher::RateLimited
#   SCOPES
#   scope (readers)
#   initialize(safe_message, scope:, **options)
#
# SignalCraft::SocialPublisher::UnknownOutcome
#   receipt (readers)
#   initialize(safe_message, receipt:, **options)
