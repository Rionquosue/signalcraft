# frozen_string_literal: true

# Where an addon sends its requests (design specifications/04, Manifest and
# discovery: approved API hosts). Each addon names its endpoints by purpose in
# its config (plugins/<id>/config.defaults.yml, copied per deployment to
# config/plugins/<id>.yml); an addon asks for them as `context.endpoint(:api)`
# and never builds provider URLs from constants of its own. The value is:
#
#   - the config's https base URL (validated against the manifest's `hosts`,
#     or a host in outbound_private_hosts such as a proxy or test server);
#   - for `instance`, the server the connection was made to (a Mastodon
#     instance, a Bluesky entryway), as an origin.
#
# Always a URL without a trailing slash.
module AddonEndpoints
  class Unknown < ArgumentError; end

  module_function

  def resolve(plugin_id, name, instance_host: nil)
    plugin_id = plugin_id.to_s
    name = name.to_s
    configured = SignalCraft::Plugins::Config.for(plugin_id)&.endpoint(name)
    raise Unknown, "the #{plugin_id} addon's config has no '#{name}' endpoint" if configured.blank?
    return configured unless configured == SignalCraft::Plugins::Config::INSTANCE
    raise Unknown, "the #{plugin_id} addon's '#{name}' endpoint needs a server" if instance_host.blank?

    origin(instance_host)
  end

  # "mastodon.social" -> "https://mastodon.social"; a stored "http://" (an
  # allowlisted LAN server) is kept.
  def origin(host_or_url)
    value = host_or_url.to_s.chomp("/")
    value.match?(%r{\Ahttps?://}) ? value : "https://#{value}"
  end

  # `endpoint(name)` for the contexts handed to addons. The including class
  # defines `endpoint_plugin_id` and `endpoint_instance_host`.
  module Access
    def endpoint(name)
      AddonEndpoints.resolve(endpoint_plugin_id, name, instance_host: endpoint_instance_host)
    end
  end
end

#
# ============================================================================
# GLOSSARY: AddonEndpoints
# ============================================================================
#
# AddonEndpoints (this file)
#   Unknown                   Raised for an endpoint the addon's config does not name.
#   resolve(plugin_id, name, instance_host:)  The config's URL, or the connection's server for `instance`.
#   origin(host_or_url)       A host or URL as an origin without a trailing slash.
#
# AddonEndpoints::Access
#   endpoint(name)            The resolved endpoint for the context's addon and server.
