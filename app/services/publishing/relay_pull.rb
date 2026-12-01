# frozen_string_literal: true

module Publishing
  # Relay pull mode (design specifications/10, Pull mode): what a relay that
  # cannot accept connections may do with its link's Rails-issued token.
  # It sees only that link's destinations and deliveries. Leases are taken
  # with FOR UPDATE SKIP LOCKED so no delivery is handed out twice.
  class RelayPull
    LEASE = 120.seconds
    MAX_LEASE_BATCH = 50
    FINISHED = %w[delivered failed unknown].freeze

    # A request the protocol refuses; `status` and `code` are what the relay is told.
    class Refused < StandardError
      attr_reader :status, :code

      def initialize(status, code, message)
        @status = status
        @code = code
        super(message)
      end
    end

    attr_reader :plugin, :token

    # The pull session for a bearer token, or nil when the token is unknown,
    # revoked or for another plugin.
    def self.authenticate(plugin_id, bearer)
      plugin = Plugin.find_by(plugin_id: plugin_id)
      return nil if plugin.nil? || bearer.blank?

      token = IntegrationToken.active.find_by(token_digest: IntegrationToken.digest(bearer), plugin_id: plugin_id,
                                              purpose: "relay_pull")
      return nil unless token

      token.update_columns(last_used_at: Time.current)
      new(plugin, token)
    end

    def initialize(plugin, token)
      @plugin = plugin
      @token = token
    end

    # The relay reports a destination, which becomes (or updates) a social
    # account of the link's workspace.
    def register_destination(destination_id, details)
      account = SocialAccount.find_or_initialize_by(workspace_id: token.workspace_id, plugin_app_registration: registration,
                                                    provider_account_id: destination_id)
      name = [details["container_name"], details["display_name"]].compact.join(" · ").presence || destination_id
      account.assign_attributes(
        plugin_id: plugin.plugin_id, display_name: name[0, 255], handle: details["display_name"], account_type: details["kind"],
        credentials: JSON.generate("mode" => "pull", "link_id" => token.link_id, "destination_id" => destination_id),
        capabilities: { "can_post" => details["can_post"] != false, "problem" => details["problem"],
                        "limits" => details["limits"] || {}, "options" => Array(details["options"]) },
        capabilities_fetched_at: Time.current, connection_status: "connected", connector: token.creator
      )
      account.connected_at ||= Time.current
      account.save!
      account
    end

    MAX_WAIT = 25
    # Too many relays are already waiting in this process (11-8).
    class Busy < StandardError; end

    @waiting = 0
    @current = {}
    @lock = Mutex.new

    class << self
      attr_reader :lock

      # Takes a waiting place for `link_id`; the newest waiter for a link
      # replaces the previous one, which then stops waiting.
      def enter(link_id, ticket)
        lock.synchronize do
          raise Busy if @waiting >= SignalCraft.settings.relay_long_poll_max

          @waiting += 1
          @current[link_id] = ticket
        end
      end

      def leave(link_id, ticket)
        lock.synchronize do
          @waiting -= 1
          @current.delete(link_id) if @current[link_id] == ticket
        end
      end

      def current?(link_id, ticket) = lock.synchronize { @current[link_id] == ticket }
    end

    # Like #lease, but when nothing is due waits up to `wait` seconds (at most
    # 25) for a delivery to become due (10, Pull mode; 11-8). Wakes on the
    # relay_due notification and also looks again every second. A newer wait
    # for the same link ends this one with an empty list. Raises Busy when
    # too many relays are waiting in this process.
    def wait_and_lease(limit, wait:)
      leased = lease(limit)
      wait = wait.to_i.clamp(0, MAX_WAIT)
      return leased if leased.any? || wait.zero?

      ticket = SecureRandom.hex(8)
      link_id = token.link_id.to_s
      self.class.enter(link_id, ticket)
      begin
        listen(link_id, ticket) do
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + wait
          loop do
            remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
            break if remaining <= 0 || !self.class.current?(link_id, ticket)

            yield_to_notification([remaining, 1.0].min)
            leased = lease(limit)
            break if leased.any?
          end
        end
      ensure
        self.class.leave(link_id, ticket)
      end
      leased
    end

    # Leases up to `limit` due deliveries for LEASE and returns their bodies.
    # Leases that ran out first become unknown and are never handed out again.
    def lease(limit)
      expire_leases!
      leased = RelayDelivery.transaction do
        due = RelayDelivery.lock("FOR UPDATE SKIP LOCKED").where(link_id: token.link_id, mode: "pull", status: "due")
                           .order(:created_at).limit(limit.to_i.clamp(1, MAX_LEASE_BATCH)).to_a
        due.each { |delivery| delivery.update!(status: "leased", lease_expires_at: Time.current + LEASE, updated_at: Time.current) }
        due
      end
      leased.map { |delivery| body_for(delivery) }
    end

    # This link's delivery with the idempotency key; raises Refused (404) if none.
    def delivery(idempotency_key)
      RelayDelivery.find_by(link_id: token.link_id, mode: "pull", idempotency_key: idempotency_key) ||
        raise(Refused.new(404, "delivery_not_found", "Unknown delivery"))
    end

    # Records the relay's result. Idempotent: the same result again returns
    # the stored one; a different result for a finished delivery is refused.
    def report_result(delivery, result)
      unless FINISHED.include?(result["status"])
        raise Refused.new(422, "invalid_status", "status must be delivered, failed or unknown")
      end

      if FINISHED.include?(delivery.status)
        return delivery.result if delivery.result&.slice(*result.keys) == result

        raise Refused.new(409, "result_conflict", "A different result was already reported")
      end
      delivery.update!(status: result["status"], result: result.merge("idempotency_key" => delivery.idempotency_key),
                       lease_expires_at: nil, updated_at: Time.current)
      delivery.result
    end

    # More time for a large upload; only while the lease is still held.
    def extend_lease(delivery)
      unless delivery.leased? && delivery.lease_expires_at > Time.current
        raise Refused.new(409, "not_leased", "The delivery is not leased")
      end

      delivery.update!(lease_expires_at: Time.current + LEASE, updated_at: Time.current)
      delivery.lease_expires_at
    end

    private

    def listen(_link_id, _ticket)
      @raw = RelayDelivery.connection.raw_connection
      @raw.exec("LISTEN relay_due")
      yield
    ensure
      @raw&.exec("UNLISTEN relay_due")
    end

    # Waits for a notification (any link: the lease that follows checks this one).
    def yield_to_notification(seconds)
      @raw.wait_for_notify(seconds)
    end

    def registration
      PluginAppRegistration.create_or_find_by!(plugin_id: plugin.plugin_id, instance_host: "relay-pull") do |record|
        record.assign_attributes(credentials_source: "operator_config",
                                 redirect_uri: "#{SignalCraft.settings.public_base_url}/integrations/#{plugin.plugin_id}/callback")
      end
    end

    def expire_leases!
      RelayDelivery.where(link_id: token.link_id, status: "leased").where("lease_expires_at <= ?", Time.current)
                   .update_all(status: "unknown", lease_expires_at: nil, updated_at: Time.current)
    end

    def body_for(delivery)
      attempt = delivery.publish_attempt
      context = Publishing::Context.new(attempt)
      addon = Publishing::Addons.publisher_for(plugin)
      handles = Array(context.checkpoints.load&.fetch("media_handles", nil))
      body = addon.send(:delivery_body, context, Publishing::Snapshot.to_dto(attempt.snapshot), handles,
                        delivery.idempotency_key, delivery, context.credentials)
      body.merge(lease_expires_at: delivery.lease_expires_at.utc.iso8601)
    end
  end
end

#
# ============================================================================
# GLOSSARY: Publishing::RelayPull
# ============================================================================
#
# Publishing::RelayPull (this file)
#   LEASE
#   MAX_LEASE_BATCH
#   FINISHED
#   plugin, token (readers)
#   self.authenticate(plugin_id, bearer)  The pull session for a bearer token, or nil when the token is unknown,
#                             revoked or for another plugin.
#   initialize(plugin, token)
#   register_destination(destination_id, details)  The relay reports a destination, which becomes (or updates) a
#                             social account of the link's workspace.
#   MAX_WAIT
#   lock (readers)
#   self.enter(link_id, ticket)  Takes a waiting place for `link_id`; the newest waiter for a link replaces the
#                             previous one, which then stops waiting.
#   self.leave(link_id, ticket)
#   self.current?(link_id, ticket)
#   wait_and_lease(limit, wait:)  Like #lease, but when nothing is due waits up to `wait` seconds (at most 25)
#                             for a delivery to become due (10, Pull mode; 11-8).
#   lease(limit)              Leases up to `limit` due deliveries for LEASE and returns their bodies.
#   delivery(idempotency_key)  This link's delivery with the idempotency key; raises Refused (404) if none.
#   report_result(delivery, result)  Records the relay's result.
#   extend_lease(delivery)    More time for a large upload; only while the lease is still held.
#   (private)
#   listen(_link_id, _ticket)
#   yield_to_notification(seconds)  Waits for a notification (any link: the lease that follows checks this one).
#   registration
#   expire_leases!
#   body_for(delivery)
#
# Publishing::RelayPull::Refused
#   status, code (readers)
#   initialize(status, code, message)
