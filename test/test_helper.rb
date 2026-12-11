ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "tmpdir"

Dir[File.expand_path("support/**/*.rb", __dir__)].each { |file| require file }

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    PASSWORD = "correct horse battery staple"
  end
end

# Builds posts, targets and queue slots for scheduling and publishing tests.
module SchedulingHelper
  def daily_slots!(queue, *times)
    queue.replace_slots!((1..7).to_a.product(times), timezone: queue.timezone, by: users(:alice))
  end

  def new_target(account: social_accounts(:studio_bluesky), body: "Queued post", occurrence: 1)
    post = Post.create!(workspace: account.workspace, body: body, creator: users(:alice))
    PostTarget.create!(workspace: account.workspace, post: post, social_account: account, occurrence: occurrence,
                       mode: "queue", state: "draft", creator: users(:alice))
  end

  def queued_target(**options)
    new_target(**options).schedule!(by: users(:alice), mode: "queue")
  end
end

# Routes the fixture Bluesky account to FakeSocialAddon and enables it.
module PublishingHelper
  def use_fake_addon!(entrypoint = "FakeSocialAddon")
    FakeSocialAddon.reset!
    plugin = plugins(:bluesky)
    plugin.update!(manifest: plugin.manifest.merge("entrypoint" => entrypoint))
    WorkspacePlugin.find_or_create_by!(workspace: workspaces(:studio), plugin: plugin) do |enablement|
      enablement.assign_attributes(enabled: true, settings_schema_version: 1)
    end
  end
end

class ActiveSupport::TestCase
  include SchedulingHelper
  include PublishingHelper
end

module SignInHelper
  def sign_in_as(user, password: ActiveSupport::TestCase::PASSWORD)
    post session_path, params: { email: user.email, password: password }
  end
end

class ActionDispatch::IntegrationTest
  include SignInHelper
end

# Original assets in a per-test media library, and a fake FFmpeg service per test.
module MediaHelper
  def before_setup
    super
    @media_library = Dir.mktmpdir("medialibrary")
    Media::Library.root = Pathname.new(@media_library)
  end

  def after_teardown
    Media::Library.root = nil
    FileUtils.rm_rf(@media_library) if @media_library
    super
  end

  # An original with its file in the library; uploads still in progress
  # ("uploading") keep their bytes as chunks instead.
  def original_asset(bytes = Random.bytes(3000), chunk: 1024, type: "image/png", state: "uploaded", name: "photo.png")
    path = state == "uploading" ? nil : library_file(name, bytes)
    asset = MediaAsset.create!(workspace: workspaces(:studio), kind: "original", state: state, byte_size: bytes.bytesize,
                               sha256: Digest::SHA256.digest(bytes), declared_content_type: type,
                               original_filename: name, library_path: path)
    if state == "uploading"
      (0...bytes.bytesize).step(chunk).each_with_index do |offset, seq|
        MediaChunk.insert!({ media_asset_id: asset.id, seq: seq, data: bytes.byteslice(offset, chunk) })
      end
    end
    asset
  end

  # Writes bytes into the test library under `name` (or name_2, …); returns the library path.
  def library_file(name, bytes)
    file = Media::Library.incoming_path(SecureRandom.uuid)
    File.binwrite(file, bytes)
    Media::Library.place!(file, name)
  end

  def stored_bytes(asset)
    (asset.library_path ? Media::Library.reader(asset) : Media::Chunks.reader(asset)).to_a.join.b
  end

  def start_ffmpeg!
    @ffmpeg = FakeFfmpegService.new
  end

  def teardown
    @ffmpeg&.stop
    super
  end
end

class ActiveSupport::TestCase
  include MediaHelper
end

# Addon contexts reach in-process fake providers on loopback through this client.
module AddonHttpHelper
  def with_addon_http(http)
    original = SignalCraft::HttpClient.method(:for_addons)
    SignalCraft::HttpClient.define_singleton_method(:for_addons) { |**| http }
    yield
  ensure
    SignalCraft::HttpClient.define_singleton_method(:for_addons, original)
  end

  def loopback_http = SignalCraft::HttpClient.new(allowed_private_hosts: ["127.0.0.1"])

  # Installs a first-party addon from plugins/ for this test.
  def install_addon!(plugin_id)
    manifest = YAML.safe_load_file(Rails.root.join("plugins", plugin_id, "signalcraft_plugin.yml"))
    plugin = Plugin.find_or_initialize_by(plugin_id: plugin_id)
    plugin.update!(kind: manifest["kind"], version: manifest["version"], plugin_api: manifest["plugin_api"],
                   manifest: manifest, load_status: "loaded", last_seen_at: Time.current)
    WorkspacePlugin.for(workspaces(:studio), plugin).update!(enabled: true)
    plugin
  end
end

class ActiveSupport::TestCase
  include AddonHttpHelper
end

# Settings are frozen after boot; tests that need another value swap them for the block.
module SettingsHelper
  def with_settings(**overrides)
    settings = SignalCraft.settings
    original = settings.instance_variable_get(:@values)
    settings.instance_variable_set(:@values, original.merge(overrides).freeze)
    yield
  ensure
    settings.instance_variable_set(:@values, original)
  end

  # Replaces parts of an addon's config (config/plugins/<id>.yml) for the
  # rest of the test, starting from its shipped defaults, e.g.
  # use_plugin_config("x", credentials: { "client_id" => "id" }, monthly_budget_usd: 25).
  # Values are used as given: nothing is validated or encrypted.
  def use_plugin_config(plugin_id, **changes)
    config = SignalCraft::Plugins::Config
    plugin_id = plugin_id.to_s
    @plugin_configs ||= {}
    base = @plugin_configs[plugin_id] || config.read_yaml(config.defaults_path(plugin_id)) || {}
    data = base.merge(changes.transform_keys(&:to_s)) do |_key, old, new|
      old.is_a?(Hash) && new.is_a?(Hash) ? old.merge(new.transform_keys(&:to_s)) : new
    end
    @plugin_configs[plugin_id] = data
    config.override!(plugin_id, config.new(plugin_id, data))
  end

  # The same for the block only.
  def with_plugin_config(plugin_id, **changes)
    before = @plugin_configs&.dup
    use_plugin_config(plugin_id, **changes)
    yield
  ensure
    @plugin_configs = before
    config = SignalCraft::Plugins::Config
    previous = before&.dig(plugin_id.to_s)
    previous ? config.override!(plugin_id, config.new(plugin_id.to_s, previous)) : config.clear_override!(plugin_id)
  end

  # Points addons' endpoints at test servers for the rest of the test, e.g.
  # { "x" => { "api" => server.origin } }.
  def use_provider_endpoints(map)
    map.each { |plugin_id, endpoints| use_plugin_config(plugin_id, endpoints: endpoints) }
  end

  def after_teardown
    SignalCraft::Plugins::Config.clear_overrides!
    @plugin_configs = nil
    super
  end
end

# Tests read each addon's shipped defaults, never a config/plugins/<id>.yml
# generated in this checkout for development.
SignalCraft::Plugins::Config.directory = Pathname(Dir.mktmpdir("signalcraft-plugin-config"))

class ActiveSupport::TestCase
  include SettingsHelper
end

# Runs the metrics poller for a published target once it is due.
module MetricsHelper
  def poll_metrics!(target, http)
    travel_to target.reload.metrics_next_poll_at + 1.second
    with_addon_http(http) { Metrics::Poller.new.run }
    PostMetricSnapshot.where(post_target_id: target.id).to_h { |s| [s.metric_key, [s.value.to_f, s.provider_name]] }
  end
end

class ActiveSupport::TestCase
  include MetricsHelper
end

# Real service tests use the dedicated local Compose service and synthetic fixtures.
module RealEncoderTest
  def real_encoder_directory
    path = ENV["SC_REAL_CROP_DIR"]
    skip "Run tests/automatic_publish.sh for real provider conversion coverage" if path.blank?
    Pathname.new(path)
  end

  def run_real_encoder!(request)
    client = SignalCraft::FfmpegClient.new(base_url: "http://cropffmpeg:8080", api_key: "local-backend-test-key-only-0123456789abcdef")
    35.times do
      Media::Processor.new(client: client).run
      break if request.reload.completed? || request.failed?

      travel_to [request.next_attempt_at, Time.current].compact.max + 1.second
      sleep 0.2
    end
    assert request.reload.completed?, request.attributes.slice("state", "error_code").inspect
    request.result_asset
  end
end

#
# ============================================================================
# GLOSSARY: ActiveSupport::TestCase
# ============================================================================
#
# ActiveSupport::TestCase (this file)
#   PASSWORD
#
# SchedulingHelper
#   daily_slots!(queue, *times)
#   new_target(account: social_accounts(:studio_bluesky), body: "Queued post", occurrence: 1)
#   queued_target(**options)
#
# PublishingHelper
#   use_fake_addon!(entrypoint = "FakeSocialAddon")
#
# SignInHelper
#   sign_in_as(user, password:)
#
# MediaHelper
#   before_setup
#   after_teardown
#   original_asset(bytes = Random.bytes(3000), chunk: 1024, type: "image/png", state: "uploaded",
#                  name: "photo.png")  An original with its file in the library; uploads still in progress
#                             ("uploading") keep their bytes as chunks instead.
#   library_file(name, bytes)  Writes bytes into the test library under `name` (or name_2, …); returns the
#                             library path.
#   stored_bytes(asset)
#   start_ffmpeg!
#   teardown
#
# AddonHttpHelper
#   with_addon_http(http)
#   loopback_http
#   install_addon!(plugin_id)  Installs a first-party addon from plugins/ for this test.
#
# SettingsHelper
#   with_settings(**overrides)
#   use_plugin_config(plugin_id, **changes)  Replaces parts of an addon's config for the rest of the test.
#   with_plugin_config(plugin_id, **changes)  The same for the block only.
#   use_provider_endpoints(map)  Points addons' endpoints at test servers for the rest of the test.
#   after_teardown
#
# MetricsHelper
#   poll_metrics!(target, http)
#
# RealEncoderTest
#   real_encoder_directory    Where tests/automatic_publish.sh collects real conversions; skips without it.
#   run_real_encoder!(request)  Runs a processing request through the local Compose FFmpeg service.
