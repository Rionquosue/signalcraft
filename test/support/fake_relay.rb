# frozen_string_literal: true

require "digest"
require "json"
require "net/http"
require "puma"

# A push-mode relay for addon tests (design specifications/10): destinations,
# idempotent deliveries that fetch and verify media from Rails, and delivery
# polling. Tests decide whether deliveries finish at once or later.
class FakeRelay
  TOKEN = "relay-token-#{'r' * 40}".freeze
  DESTINATION = "dst_news"

  attr_reader :deliveries, :calls
  attr_accessor :can_post, :queue_first, :limits, :media_fetcher

  def initialize
    @deliveries = {}
    @calls = []
    @can_post = true
    @limits = { "max_text_chars" => 4000, "max_attachments" => 10, "max_attachment_bytes" => 10_485_760,
                "media_types" => %w[image/jpeg image/png video/mp4] }
    @server = Puma::Server.new(method(:call), nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @server.run
  end

  def url = "http://127.0.0.1:#{@server.connected_ports.first}/relay/v1"

  def stop = @server.stop(true)

  # Finishes queued deliveries, as the relay's sender loop would.
  def send_queued!
    @deliveries.each_value { |d| d["status"] = "delivered" if d["status"] == "queued" }
  end

  def call(env)
    request = Rack::Request.new(env)
    @calls << [request.request_method, request.path]
    return error(404, "destination_not_found", "Unknown destination") unless env["HTTP_AUTHORIZATION"] == "Bearer #{TOKEN}"

    case [request.request_method, request.path]
    in ["GET", "/relay/v1/destinations/#{DESTINATION}"]
      json("destination_id" => DESTINATION, "kind" => "discord_channel", "display_name" => "#news",
           "container_name" => "Studio Community", "can_post" => can_post, "problem" => can_post ? nil : "missing_permission",
           "limits" => limits, "options" => %w[mention_role_ids publish_announcement suppress_link_previews])
    in ["POST", "/relay/v1/deliveries"] then deliver(JSON.parse(request.body.read))
    in ["GET", %r{\A/relay/v1/deliveries/(\w+)\z}]
      delivery = @deliveries[Regexp.last_match(1)] or return error(404, "delivery_not_found", "Unknown delivery")
      json(resource(delivery))
    else error(404, "not_found", "Not found")
    end
  end

  private

  def deliver(body)
    key = body["idempotency_key"]
    if (existing = @deliveries[key])
      return error(409, "idempotency_conflict", "Different body") unless existing["body"] == body.except("media", "scheduled_for")

      return existing["status"] == "delivered" ? json(resource(existing)) : json({ "status" => existing["status"] }, 202)
    end
    return error(422, "text_too_long", "Text too long") if body["text"].length > limits["max_text_chars"]

    media = body["media"].map do |item|
      next item unless media_fetcher

      bytes = media_fetcher.call(item["fetch_url"])
      return error(422, "attachment_hash_mismatch", "Hash mismatch", delivery_state: "not_submitted") unless
        Digest::SHA256.hexdigest(bytes) == item["sha256"]

      item.merge("bytes" => bytes)
    end
    @deliveries[key] = { "key" => key, "body" => body.except("media", "scheduled_for"), "media" => media,
                         "status" => queue_first ? "queued" : "delivered" }
    queue_first ? json({ "status" => "queued" }, 202) : json(resource(@deliveries[key]))
  end

  def resource(delivery)
    delivered = delivery["status"] == "delivered"
    { "idempotency_key" => delivery["key"], "status" => delivery["status"], "error" => nil,
      "delivered_at" => delivered ? Time.now.utc.iso8601 : nil,
      "message_ids" => delivered ? ["13012345#{@deliveries.keys.index(delivery['key'])}"] : [],
      "message_url" => delivered ? "https://discord.com/channels/1/2/13012345#{@deliveries.keys.index(delivery['key'])}" : nil }
  end

  def json(data, code = 200) = [code, { "content-type" => "application/json" }, [JSON.generate(data)]]

  def error(status, code, message, delivery_state: "not_submitted")
    json({ "error" => { "code" => code, "message" => message, "retryable" => false, "delivery_state" => delivery_state } }, status)
  end
end

#
# ============================================================================
# GLOSSARY: FakeRelay
# ============================================================================
#
# FakeRelay (this file)
#   TOKEN
#   DESTINATION
#   deliveries, calls (readers)
#   can_post, queue_first, limits, media_fetcher (accessors)
#   initialize
#   url
#   stop
#   send_queued!              Finishes queued deliveries, as the relay's sender loop would.
#   call(env)
#   (private)
#   deliver(body)
#   resource(delivery)
#   json(data, code = 200)
#   error(status, code, message, delivery_state:)
