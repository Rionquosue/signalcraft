# frozen_string_literal: true

require "ipaddr"
require "json"
require "net/http"
require "resolv"
require "securerandom"
require "uri"

module SignalCraft
  # The host HTTP client handed to addons as `context.http` (design
  # specifications/02, Security and operations; 04, Context services).
  #
  # - HTTPS only, with certificate verification. Plain HTTP is allowed only
  #   for hosts the operator allowlisted (private federated instances).
  # - Every destination, including each redirect, is resolved once and the
  #   connection is made to that checked address, so a DNS answer that
  #   changes between check and connect (rebinding) cannot reach a private,
  #   loopback, link-local or metadata address.
  # - Bounded redirects, response size and time: 5 s connect, 30 s per read,
  #   120 s overall by default.
  class HttpClient
    class Error < StandardError; end
    class BlockedDestination < Error; end
    class ResponseTooLarge < Error; end
    class Timeout < Error; end
    # Nothing was sent: the connection could not be opened.
    class ConnectionFailed < Error; end

    Response = Struct.new(:status, :headers, :body, :url, keyword_init: true) do
      def success? = status.between?(200, 299)

      def json
        JSON.parse(body)
      end
    end

    REDIRECTS = [301, 302, 303, 307, 308].freeze

    # The client every addon context gets, with the operator's allowlist.
    # `before_request` is called as (method, uri) before each request,
    # redirects included; raising stops the request before anything is sent
    # (ProviderRateLimit).
    def self.for_addons(before_request: nil)
      new(allowed_private_hosts: Array(SignalCraft.settings.outbound_private_hosts), before_request: before_request)
    end
    # Ranges never reachable from addons unless the host is allowlisted.
    BLOCKED_RANGES = %w[
      0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.0.2.0/24
      192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
      ::/128 ::1/128 64:ff9b::/96 100::/64 2001:db8::/32 fc00::/7 fe80::/10 ff00::/8
    ].map { |range| IPAddr.new(range) }.freeze

    def initialize(allowed_private_hosts: [], connect_timeout: 5, read_timeout: 30, overall_timeout: 120,
                   max_body_bytes: 10 * 1024 * 1024, max_redirects: 5, resolver: Resolv, before_request: nil)
      @allowed = allowed_private_hosts.map { |host| host.to_s.downcase }.to_set
      @connect_timeout = connect_timeout
      @read_timeout = read_timeout
      @overall_timeout = overall_timeout
      @max_body_bytes = max_body_bytes
      @max_redirects = max_redirects
      @resolver = resolver
      @before_request = before_request
    end

    %w[get post put patch delete head].each do |verb|
      define_method(verb) { |url, **options, &block| request(verb.upcase, url, **options, &block) }
    end

    # Performs a request, following redirects. `json:` or `form:` encode the
    # body. With a block, the body is streamed to it in segments and the
    # response's body is nil; otherwise it is buffered up to the size limit.
    #
    # `multipart:` streams a multipart/form-data body without holding the
    # file in memory: { fields: { name => value }, file: { name:, filename:,
    # content_type:, size:, open: -> { enumerator of byte strings } } }.
    # `stream:` sends a raw body the same way: { size:, open: -> { enumerator } }.
    def request(method, url, headers: {}, body: nil, json: nil, form: nil, multipart: nil, stream: nil,
                max_body_bytes: @max_body_bytes, &block)
      deadline = monotonic + @overall_timeout
      headers = headers.dup
      if json
        body = JSON.generate(json)
        headers["Content-Type"] ||= "application/json"
      elsif form
        body = URI.encode_www_form(form)
        headers["Content-Type"] ||= "application/x-www-form-urlencoded"
      elsif multipart
        body = Multipart.new(**multipart)
        headers["Content-Type"] = body.content_type
      elsif stream
        body = Stream.new(**stream)
      end
      uri = URI(url.to_s)

      (@max_redirects + 1).times do
        @before_request&.call(method, uri)
        response = perform(method, uri, headers, body, max_body_bytes, deadline, &block)
        location = response.headers["location"]
        return response unless REDIRECTS.include?(response.status) && location

        next_uri = uri + location
        headers = headers.reject { |name, _| name.casecmp?("authorization") || name.casecmp?("cookie") } if next_uri.host != uri.host
        if response.status == 303 || (response.status != 307 && response.status != 308 && method == "POST")
          method = "GET"
          body = nil
          headers = headers.reject { |name, _| name.casecmp?("content-type") }
        end
        uri = next_uri
      end
      raise Error, "too many redirects"
    end

    # Plain HTTP is allowed only for allowlisted private hosts.
    def plain_http_allowed?(host) = @allowed.include?(host.to_s.downcase)

    # The address to connect to for `uri`, after the destination checks.
    def checked_address(uri)
      host = uri.host.to_s.downcase.delete_prefix("[").delete_suffix("]")
      raise BlockedDestination, "URL has no host" if host.empty?
      raise BlockedDestination, "only HTTPS is allowed" unless uri.scheme == "https" || (uri.scheme == "http" && @allowed.include?(host))
      raise BlockedDestination, "credentials in URLs are not allowed" if uri.userinfo

      addresses = ip_literal?(host) ? [host] : @resolver.getaddresses(host).map(&:to_s)
      raise Error, "could not resolve #{host}" if addresses.empty?
      return addresses.first if @allowed.include?(host)

      addresses.each do |address|
        ip = IPAddr.new(address)
        ip = ip.native if ip.ipv4_mapped? || ip.ipv4_compat?
        raise BlockedDestination, "#{host} resolves to a private or reserved address" if BLOCKED_RANGES.any? { |r| r.include?(ip) }
      end
      addresses.first
    end

    private

    def perform(method, uri, headers, body, max_body_bytes, deadline, &block)
      address = checked_address(uri)
      http = Net::HTTP.new(uri.host, uri.port)
      http.ipaddr = address
      http.use_ssl = uri.scheme == "https"
      http.verify_mode = OpenSSL::SSL::VERIFY_PEER
      http.open_timeout = @connect_timeout
      http.read_timeout = [@read_timeout, remaining(deadline)].min
      http.write_timeout = [@read_timeout, remaining(deadline)].min

      request = Net::HTTPGenericRequest.new(method, !body.nil?, method != "HEAD", uri.request_uri)
      headers.each { |name, value| request[name] = value }
      request["User-Agent"] ||= "SignalCraft"
      # Uncompressed, so the body can be checked against Content-Length.
      request["Accept-Encoding"] = "identity"
      if body.is_a?(Multipart)
        request.body_stream = body.rewind
        request["Content-Length"] = body.length.to_s
      elsif body
        request.body = body
      end

      result = nil
      http.start do
        http.request(request) do |response|
          result = Response.new(status: response.code.to_i, url: uri.to_s,
                                headers: response.each_header.to_h { |name, value| [name.downcase, value] })
          next if REDIRECTS.include?(result.status) && response["location"]

          result.body = read(response, max_body_bytes, deadline, &block)
        end
      end
      result
    rescue Net::OpenTimeout, SocketError, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ENETUNREACH => e
      raise ConnectionFailed, "#{uri.host}: #{e.class}"
    rescue Net::ReadTimeout, Net::WriteTimeout
      raise Timeout, "#{uri.host} did not respond in time"
    rescue OpenSSL::SSL::SSLError, SystemCallError, IOError, EOFError => e
      raise Error, "#{uri.host}: #{e.class}"
    end

    def read(response, max_body_bytes, deadline)
      buffer = block_given? ? nil : +"".b
      size = 0
      response.read_body do |segment|
        size += segment.bytesize
        raise ResponseTooLarge, "response exceeded #{max_body_bytes} bytes" if size > max_body_bytes
        raise Timeout, "the request took longer than #{@overall_timeout} seconds" if monotonic > deadline

        block_given? ? yield(segment) : buffer << segment
      end
      # A connection closed early can look like a clean end of the body.
      expected = response["content-length"]&.to_i
      raise Error, "the response ended after #{size} of #{expected} bytes" if expected && size != expected && !response["content-encoding"]

      buffer
    end

    # A multipart/form-data body read by Net::HTTP as a stream.
    class Multipart
      attr_reader :content_type, :length

      def initialize(fields: {}, file: nil)
        boundary = "signalcraft-#{SecureRandom.hex(16)}"
        @content_type = "multipart/form-data; boundary=#{boundary}"
        head = +"".b
        fields.each do |name, value|
          head << "--#{boundary}\r\nContent-Disposition: form-data; name=\"#{safe(name)}\"\r\n\r\n#{value}\r\n".b
        end
        @tail = "--#{boundary}--\r\n".b
        if file
          head << ("--#{boundary}\r\nContent-Disposition: form-data; name=\"#{safe(file[:name])}\"; " \
                   "filename=\"#{safe(file[:filename] || 'upload')}\"\r\nContent-Type: #{file[:content_type]}\r\n\r\n").b
          @tail = "\r\n".b + @tail
        end
        @head = head
        @file = file
        @length = head.bytesize + (file ? file[:size] : 0) + @tail.bytesize
      end

      def rewind
        file = @file
        head = @head
        tail = @tail
        @parts = Enumerator.new do |out|
          out << head
          file[:open].call.each { |chunk| out << chunk.b } if file
          out << tail
        end
        @buffer = +"".b
        self
      end

      def read(length = nil, outbuf = nil)
        while (length.nil? || @buffer.bytesize < length) && (part = next_part)
          @buffer << part
        end
        data = length ? @buffer.slice!(0, length) : @buffer.slice!(0..)
        return nil if data.empty? && length&.positive?

        outbuf ? outbuf.replace(data) : data
      end

      private

      def next_part
        @parts.next
      rescue StopIteration
        nil
      end

      def safe(value) = value.to_s.gsub(/["\\\r\n]/, "_")[0, 255]
    end

    # A raw body of known size read by Net::HTTP as a stream.
    class Stream < Multipart
      def initialize(size:, open:) # rubocop:disable Lint/MissingSuper
        @head = +"".b
        @tail = +"".b
        @file = { open: open }
        @length = size
      end
    end

    def remaining(deadline)
      left = deadline - monotonic
      raise Timeout, "the request took longer than #{@overall_timeout} seconds" if left <= 0

      left
    end

    def ip_literal?(host)
      IPAddr.new(host)
      true
    rescue IPAddr::InvalidAddressError
      false
    end

    def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end

#
# ============================================================================
# GLOSSARY: SignalCraft::HttpClient
# ============================================================================
#
# SignalCraft::HttpClient (this file)
#   Response (status, headers, body, url)
#   success?
#   json
#   REDIRECTS
#   self.for_addons(before_request:)  The client every addon context gets, with the operator's allowlist;
#                             `before_request` runs before each request (ProviderRateLimit).
#   BLOCKED_RANGES            Ranges never reachable from addons unless the host is allowlisted.
#   initialize
#   request                   Performs a request, following redirects.
#   plain_http_allowed?(host)  Plain HTTP is allowed only for allowlisted private hosts.
#   checked_address(uri)      The address to connect to for `uri`, after the destination checks.
#   (private)
#   perform(method, uri, headers, body, max_body_bytes, deadline, &block)
#   read(response, max_body_bytes, deadline)
#   remaining(deadline)
#   ip_literal?(host)
#   monotonic
#
# SignalCraft::HttpClient::Multipart
#   content_type, length (readers)
#   initialize(fields: {}, file: nil)
#   rewind
#   read(length = nil, outbuf = nil)
#   (private)
#   next_part
#   safe(value)
#
# SignalCraft::HttpClient::Stream
#   initialize(size:, open:)
