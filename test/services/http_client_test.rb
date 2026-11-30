# frozen_string_literal: true

require "test_helper"

# The host HTTP client's destination, redirect, size and time limits
# (design specifications/02, Security and operations).
class HttpClientTest < ActiveSupport::TestCase
  # Maps names to fixed addresses, like DNS.
  class FakeResolver
    def initialize(map) = @map = map
    def getaddresses(host) = Array(@map[host])
  end

  setup do
    @app = lambda do |env|
      case env["PATH_INFO"]
      when "/ok" then [200, { "content-type" => "text/plain", "x-auth" => env["HTTP_AUTHORIZATION"].to_s }, ["hello"]]
      when "/big" then [200, {}, ["x" * 5000]]
      when "/slow" then sleep(2) || [200, {}, ["late"]]
      when "/to-ok" then [302, { "location" => "http://local.test:#{@port}/ok" }, []]
      when "/to-other" then [302, { "location" => "http://other.test:#{@port}/ok" }, []]
      when "/to-metadata" then [302, { "location" => "http://169.254.169.254/latest/meta-data/" }, []]
      when "/loop" then [302, { "location" => "/loop" }, []]
      when "/post-303" then [303, { "location" => "/echo" }, []]
      when "/echo" then [200, {}, [env["REQUEST_METHOD"]]]
      end
    end
    @server = Puma::Server.new(@app, nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
    @server.add_tcp_listener("127.0.0.1", 0)
    @port = @server.connected_ports.first
    @server.run
    resolver = FakeResolver.new("local.test" => "127.0.0.1", "other.test" => "127.0.0.1",
                                "rebind.test" => "10.0.0.7", "public.test" => "93.184.216.34")
    @client = SignalCraft::HttpClient.new(allowed_private_hosts: %w[local.test other.test], resolver: resolver,
                                          max_body_bytes: 1000, overall_timeout: 10, read_timeout: 1)
  end

  teardown { @server.stop(true) }

  def url(path, host: "local.test") = "http://#{host}:#{@port}#{path}"

  test "reaches an allowlisted private host and follows redirects" do
    response = @client.get(url("/to-ok"), headers: { "Authorization" => "Bearer secret" })
    assert_equal [200, "hello", "Bearer secret"], [response.status, response.body, response.headers["x-auth"]]
  end

  test "drops credentials when a redirect changes host" do
    response = @client.get(url("/to-other"), headers: { "Authorization" => "Bearer secret" })
    assert_equal "", response.headers["x-auth"]
  end

  test "a 303 after POST becomes a GET" do
    assert_equal "GET", @client.post(url("/post-303"), json: { a: 1 }).body
  end

  test "blocks private, loopback, link-local and metadata destinations" do
    ["http://127.0.0.1/", "https://127.0.0.1/", "https://[::1]/", "https://169.254.169.254/latest/meta-data/",
     "https://10.1.2.3/", "https://[::ffff:192.168.1.1]/", "https://rebind.test/"].each do |target|
      assert_raises(SignalCraft::HttpClient::BlockedDestination, target) { @client.get(target) }
    end
  end

  test "redirects are checked like the first request" do
    assert_raises(SignalCraft::HttpClient::BlockedDestination) { @client.get(url("/to-metadata")) }
    assert_raises(SignalCraft::HttpClient::Error) { @client.get(url("/loop")) }
  end

  test "requires HTTPS except for allowlisted hosts, and no credentials in URLs" do
    assert_raises(SignalCraft::HttpClient::BlockedDestination) { @client.get("http://public.test/") }
    assert_raises(SignalCraft::HttpClient::BlockedDestination) { @client.get("https://user:pw@public.test/") }
    assert_equal "93.184.216.34", @client.checked_address(URI("https://public.test/"))
  end

  test "bounds response size and time" do
    assert_raises(SignalCraft::HttpClient::ResponseTooLarge) { @client.get(url("/big")) }
    streamed = +""
    @client.get(url("/big"), max_body_bytes: 10_000) { |segment| streamed << segment }
    assert_equal 5000, streamed.size
    assert_raises(SignalCraft::HttpClient::Timeout) { @client.get(url("/slow")) }
  end
end

#
# ============================================================================
# GLOSSARY: HttpClientTest
# ============================================================================
#
# HttpClientTest (this file)
#   url(path, host: "local.test")
#   test "reaches an allowlisted private host and follows redirects"
#   test "drops credentials when a redirect changes host"
#   test "a 303 after POST becomes a GET"
#   test "blocks private, loopback, link-local and metadata destinations"
#   test "redirects are checked like the first request"
#   test "requires HTTPS except for allowlisted hosts, and no credentials in URLs"
#   test "bounds response size and time"
#
# HttpClientTest::FakeResolver
#   initialize(map)
#   getaddresses(host)
