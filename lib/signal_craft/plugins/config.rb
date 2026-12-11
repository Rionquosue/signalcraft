# frozen_string_literal: true

require "fileutils"
require "json"
require "uri"
require "yaml"
require_relative "secret_box"

module SignalCraft
  module Plugins
    # Each addon's API settings: where it sends requests, the deployment's
    # app credentials for it, how often it may call the provider and what it
    # may spend (docs/plugins/configuration.md).
    #
    #   plugins/<id>/config.defaults.yml   shipped with the addon; no secrets
    #   config/plugins/<id>.yml            generated per deployment; gitignored
    #
    # `signalcraft:plugins:config` (run by the migrate role) writes the
    # deployment file from the defaults: values already in it are kept, keys
    # new in the defaults are added, credential values are encrypted
    # (SecretBox). The first time, it takes the values the deployment kept in
    # the older provider_endpoints, provider_app_credentials and
    # provider_budgets settings.
    #
    # Endpoints must be https on one of the manifest's `hosts` (the security
    # allowlist), or a host the operator allowlisted in outbound_private_hosts
    # (a proxy, a LAN server), or `instance` where the defaults say so.
    class Config
      class Invalid < StandardError
        attr_reader :errors

        def initialize(plugin_id, errors)
          @errors = errors
          super("#{plugin_id} config: #{errors.join('; ')}")
        end
      end

      DEFAULTS_FILE = "config.defaults.yml"
      SCHEMA_VERSION = 1
      KEYS = %w[schema_version endpoints credentials rate_limits metrics_poll_after monthly_budget_usd].freeze
      INSTANCE = "instance"
      NAME = /\A[a-z][a-z0-9_]{0,31}\z/
      RATE_LIMIT_KEYS = %w[name limit per_seconds scope method path].freeze
      # app: every request this deployment makes with the addon's provider app;
      # account: one connected account's requests.
      RATE_LIMIT_SCOPES = %w[app account].freeze
      METHODS = %w[GET POST PUT PATCH DELETE HEAD].freeze
      MAX_WINDOW = 31 * 86_400

      attr_reader :plugin_id, :endpoints, :rate_limits, :metrics_poll_after, :monthly_budget_micros, :source

      class << self
        attr_writer :directory

        def directory = @directory || SignalCraft.config_dir.join("plugins")
        def path(plugin_id) = directory.join("#{plugin_id}.yml")
        def defaults_path(plugin_id, plugins_dir: SignalCraft.plugins_dir) = plugins_dir.join(plugin_id.to_s, DEFAULTS_FILE)

        # The addon's config, or nil when it has none (relay addons). Read from
        # the deployment file, else the shipped defaults; reread when the file
        # changes. Raises Invalid for a file that does not validate.
        def for(plugin_id)
          plugin_id = plugin_id.to_s
          return @overrides[plugin_id] if @overrides&.key?(plugin_id)

          file = [path(plugin_id), defaults_path(plugin_id)].find(&:file?)
          return nil unless file

          stamp = [file.to_s, file.mtime.to_f, file.size]
          @cache ||= {}
          cached = @cache[plugin_id]
          return cached[1] if cached && cached[0] == stamp

          config = load(plugin_id, file)
          @cache[plugin_id] = [stamp, config]
          config
        end

        # Tests: use this config for the addon until clear_overrides!.
        def override!(plugin_id, config) = (@overrides ||= {})[plugin_id.to_s] = config
        def clear_overrides! = @overrides = nil
        def clear_override!(plugin_id) = @overrides&.delete(plugin_id.to_s)
        def clear_cache! = @cache = nil

        def load(plugin_id, file, hosts: manifest_hosts(plugin_id))
          defaults = read_yaml(defaults_path(plugin_id))
          data = read_yaml(file)
          errors = validate(data, defaults: defaults, hosts: hosts, private_hosts: private_hosts)
          raise Invalid.new(plugin_id, errors) if errors.any?

          new(plugin_id, data, source: file)
        end

        # Every problem with `data` (a parsed config file), checked against
        # the addon's defaults and the manifest's hosts.
        def validate(data, defaults:, hosts:, private_hosts: [])
          return ["must be a mapping"] unless data.is_a?(Hash)

          errors = (data.keys - KEYS).map { |key| "unknown key '#{key}'" }
          version = data["schema_version"]
          errors << "schema_version must be #{SCHEMA_VERSION}" unless version.nil? || version == SCHEMA_VERSION
          errors.concat(endpoint_errors(data["endpoints"], defaults&.dig("endpoints") || {}, hosts, private_hosts))
          errors.concat(credential_errors(data["credentials"], defaults&.dig("credentials") || {}))
          errors.concat(rate_limit_errors(data["rate_limits"]))
          errors.concat(poll_errors(data["metrics_poll_after"]))
          budget = data["monthly_budget_usd"]
          errors << "monthly_budget_usd must be a number of dollars, 0 or more" unless budget.nil? || (budget.is_a?(Numeric) && budget >= 0)
          errors
        end

        # Writes config/plugins/<id>.yml from the addon's defaults and returns
        # :created, :updated or :unchanged (nil when the addon has no
        # defaults). `legacy` is the settings object read for a first-time
        # migration. Raises Invalid without writing when the result would not
        # validate.
        def generate!(plugin_id, hosts:, legacy: nil, keys: SecretBox.primary_keys, now: Time.now)
          plugin_id = plugin_id.to_s
          defaults = read_yaml(defaults_path(plugin_id))
          return nil unless defaults

          errors = validate(defaults, defaults: defaults, hosts: hosts)
          errors << "the defaults must not contain credential values" if Hash(defaults["credentials"]).values.any? { |v| v.is_a?(String) && !v.empty? }
          raise Invalid.new("#{plugin_id} #{DEFAULTS_FILE}", errors) if errors.any?

          target = path(plugin_id)
          existing = target.file? ? read_yaml(target) : seed(plugin_id, legacy)
          raise Invalid.new(plugin_id, ["#{target} must be a mapping"]) unless existing.is_a?(Hash)

          merged = merge(plugin_id, defaults, existing, keys)
          errors = validate(merged, defaults: defaults, hosts: hosts, private_hosts: private_hosts)
          raise Invalid.new(plugin_id, errors) if errors.any?

          content = render(plugin_id, merged, now)
          return :unchanged if target.file? && strip_header(target.read) == strip_header(content)

          created = !target.file?
          write(target, content)
          created ? :created : :updated
        end

        # Sets one credential value (encrypted) in the deployment file.
        def set_credential!(plugin_id, key, value, keys: SecretBox.primary_keys, now: Time.now)
          plugin_id = plugin_id.to_s
          defaults = read_yaml(defaults_path(plugin_id)) or raise Invalid.new(plugin_id, ["the addon has no #{DEFAULTS_FILE}"])
          unless Hash(defaults["credentials"]).key?(key.to_s)
            raise Invalid.new(plugin_id, ["'#{key}' is not one of its credentials (#{Hash(defaults['credentials']).keys.join(', ')})"])
          end

          target = path(plugin_id)
          raise Invalid.new(plugin_id, ["#{target} does not exist; run signalcraft:plugins:config first"]) unless target.file?

          data = read_yaml(target)
          data["credentials"] = Hash(data["credentials"])
          data["credentials"][key.to_s] =
            if [true, false].include?(defaults["credentials"][key.to_s])
              %w[true yes 1].include?(value.to_s.strip.downcase)
            elsif blank?(value)
              nil
            else
              SecretBox.encrypt(value, name: "#{plugin_id}/#{key}", keys: keys)
            end
          write(target, render(plugin_id, data, now))
        end

        def read_yaml(file)
          return nil unless file.file?

          YAML.safe_load(file.read, permitted_classes: [], aliases: false) || {}
        rescue Psych::Exception => e
          raise Invalid.new(file.basename.to_s, ["is not valid YAML (#{e.message.lines.first&.strip})"])
        end

        def manifest_hosts(plugin_id)
          manifest = SignalCraft.plugins_dir.join(plugin_id.to_s, "signalcraft_plugin.yml")
          return [] unless manifest.file?

          Array((YAML.safe_load(manifest.read) || {})["hosts"])
        end

        def private_hosts = Array(SignalCraft.settings.outbound_private_hosts).map { |h| h.to_s.downcase }

        private

        def endpoint_errors(endpoints, defaults, hosts, private_hosts)
          return [] if endpoints.nil?
          return ["endpoints must be a mapping of names to URLs"] unless endpoints.is_a?(Hash)

          endpoints.flat_map do |name, url|
            label = "endpoints.#{name}"
            next ["#{label}: the addon has no such endpoint"] unless defaults.key?(name)
            next ["#{label}: must be set"] if blank?(url)
            next [] if url == INSTANCE && defaults[name] == INSTANCE
            next ["#{label}: must be 'instance'"] if defaults[name] == INSTANCE && url != INSTANCE

            endpoint_url_errors(label, url, hosts, private_hosts)
          end
        end

        def endpoint_url_errors(label, url, hosts, private_hosts)
          uri = URI.parse(url.to_s)
          host = uri.host.to_s.downcase
          unless %w[https http].include?(uri.scheme) && !host.empty? && uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil?
            return ["#{label}: must be an https URL without credentials, a query or a fragment"]
          end
          return [] if private_hosts.include?(host)
          return ["#{label}: must use https"] unless uri.scheme == "https"
          return [] if hosts.any? { |pattern| File.fnmatch?(pattern, host) }

          ["#{label}: #{host} is not in the manifest's hosts (#{hosts.join(', ')}) or outbound_private_hosts"]
        rescue URI::InvalidURIError
          ["#{label}: is not a valid URL"]
        end

        def credential_errors(credentials, defaults)
          return [] if credentials.nil?
          return ["credentials must be a mapping"] unless credentials.is_a?(Hash)

          credentials.flat_map do |key, value|
            next ["credentials.#{key}: the addon has no such credential"] unless defaults.key?(key)
            next [] if value.nil?
            next [] if [true, false].include?(defaults[key]) ? [true, false].include?(value) : value.is_a?(String)

            ["credentials.#{key}: must be #{[true, false].include?(defaults[key]) ? 'true or false' : 'text'}"]
          end
        end

        def rate_limit_errors(rules)
          return [] if rules.nil?
          return ["rate_limits must be a list"] unless rules.is_a?(Array)

          names = rules.filter_map { |rule| rule["name"] if rule.is_a?(Hash) }
          errors = names.tally.select { |_, count| count > 1 }.keys.map { |name| "rate_limits: '#{name}' is listed twice" }
          rules.each_with_index do |rule, index|
            label = "rate_limits[#{index}]"
            next errors << "#{label}: must be a mapping" unless rule.is_a?(Hash)

            label = "rate_limits.#{rule['name']}" if rule["name"].is_a?(String)
            errors.concat((rule.keys - RATE_LIMIT_KEYS).map { |key| "#{label}: unknown key '#{key}'" })
            errors << "#{label}: name must match #{NAME.source}" unless rule["name"].to_s.match?(NAME)
            errors << "#{label}: limit must be a whole number above 0" unless rule["limit"].is_a?(Integer) && rule["limit"].positive?
            unless rule["per_seconds"].is_a?(Integer) && rule["per_seconds"].between?(1, MAX_WINDOW)
              errors << "#{label}: per_seconds must be a whole number from 1 to #{MAX_WINDOW}"
            end
            errors << "#{label}: scope must be one of #{RATE_LIMIT_SCOPES.join(', ')}" unless RATE_LIMIT_SCOPES.include?(rule["scope"])
            errors << "#{label}: method must be one of #{METHODS.join(', ')}" unless rule["method"].nil? || METHODS.include?(rule["method"])
            unless rule["path"].nil? || (rule["path"].is_a?(String) && rule["path"].match?(%r{\A[/*]}))
              errors << "#{label}: path must be a pattern starting with / or *"
            end
          end
          errors
        end

        def poll_errors(ages)
          return [] if ages.nil?
          valid = ages.is_a?(Array) && ages.size.between?(1, 12) && ages.all? { |a| a.is_a?(Integer) && a.positive? } &&
                  ages.each_cons(2).all? { |a, b| a < b }
          valid ? [] : ["metrics_poll_after must be 1 to 12 increasing numbers of seconds after publishing"]
        end

        # The first deployment file, from the settings used before config files.
        def seed(plugin_id, legacy)
          return {} unless legacy

          data = {}
          endpoints = legacy.provider_endpoints[plugin_id]
          data["endpoints"] = endpoints.to_h unless blank?(endpoints)
          apps = begin
            raw = legacy.provider_app_credentials.to_s
            raw.empty? ? {} : JSON.parse(raw)
          rescue JSON::ParserError
            {}
          end
          app = apps.is_a?(Hash) ? apps[plugin_id] : nil
          if app.is_a?(Hash)
            app = app.dup
            # TikTok configurations written before client_id was the shared name.
            app["client_id"] ||= app.delete("client_key")
            data["credentials"] = app.transform_values { |v| [true, false, nil].include?(v) ? v : v.to_s }
          end
          budget = legacy.provider_budgets[plugin_id]
          data["monthly_budget_usd"] = budget / 1_000_000.0 if budget
          data
        end

        # Defaults, with the deployment's values kept and plaintext credentials
        # encrypted (or re-encrypted under the newest key).
        def merge(plugin_id, defaults, existing, keys)
          merged = { "schema_version" => SCHEMA_VERSION }
          merged["endpoints"] = Hash(defaults["endpoints"]).to_h { |k, v| [k, Hash(existing["endpoints"]).fetch(k, v)] }
          merged["credentials"] = Hash(defaults["credentials"]).to_h do |key, _|
            value = Hash(existing["credentials"])[key]
            name = "#{plugin_id}/#{key}"
            value = SecretBox.decrypt(value, name: name, keys: keys) if SecretBox.stale?(value, name: name, keys: keys)
            value = Hash(defaults["credentials"])[key] if value.nil?
            value = SecretBox.encrypt(value, name: name, keys: keys) if value.is_a?(String) && !value.empty? && !SecretBox.encrypted?(value)
            [key, blank?(value) ? nil : value]
          end
          %w[rate_limits metrics_poll_after monthly_budget_usd].each do |key|
            merged[key] = existing.key?(key) ? existing[key] : defaults[key]
          end
          merged.delete("credentials") if merged["credentials"].empty?
          merged
        end

        def render(plugin_id, data, now)
          <<~YAML + YAML.dump(data).delete_prefix("---\n")
            # SignalCraft config for the #{plugin_id} addon. Generated by signalcraft:plugins:config
            # from plugins/#{plugin_id}/#{DEFAULTS_FILE} (written #{now.utc.strftime('%Y-%m-%d %H:%M UTC')}).
            # Edit values here; your values are kept when it runs again. Credentials are encrypted:
            # set them with bin/rails "signalcraft:plugins:credential[#{plugin_id},KEY]".
            # Reference: docs/plugins/configuration.md
          YAML
        end

        def strip_header(text) = text.lines.reject { |line| line.start_with?("#") }.join

        # Atomic: a reader sees the old file or the new one, never half.
        def write(target, content)
          FileUtils.mkdir_p(target.dirname, mode: 0o700)
          temp = target.dirname.join(".#{target.basename}.#{Process.pid}.tmp")
          File.open(temp, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |f| f.write(content) }
          File.rename(temp, target)
        rescue Errno::EACCES, Errno::EROFS => e
          FileUtils.rm_f(temp) if temp
          raise Invalid.new(target.basename.to_s, ["cannot write #{target.dirname} (#{e.class.name.split("::").last}); " \
                                                    "the directory must be writable by UID #{Process.uid}"])
        end

        def blank?(value) = value.nil? || (value.respond_to?(:empty?) && value.empty?)
      end

      def initialize(plugin_id, data, source: nil)
        @plugin_id = plugin_id.to_s
        @source = source
        @endpoints = Hash(data["endpoints"]).transform_values { |url| url == INSTANCE ? url : url.to_s.chomp("/") }.freeze
        @credentials = Hash(data["credentials"]).freeze
        @rate_limits = Array(data["rate_limits"]).map(&:freeze).freeze
        @metrics_poll_after = data["metrics_poll_after"]&.freeze
        budget = data["monthly_budget_usd"]
        @monthly_budget_micros = budget.nil? ? nil : (budget * 1_000_000).round
        freeze
      end

      # The deployment's app credentials, decrypted for this call only.
      def credentials
        @credentials.to_h do |key, value|
          next [key, value] if value.nil?
          next [key, value] unless SecretBox.encrypted?(value)

          [key, SecretBox.decrypt(value, name: "#{plugin_id}/#{key}")]
        end.compact
      end

      # Which credentials are set, without decrypting them (true/false values as they are).
      def credential_status = @credentials.to_h { |key, value| [key, [true, false].include?(value) ? value : !value.to_s.empty?] }

      def endpoint(name) = endpoints[name.to_s]
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalCraft::Plugins::Config
# ============================================================================
#
# SignalCraft::Plugins::Config (this file)
#   Invalid                   Every problem with a config file.
#   DEFAULTS_FILE, SCHEMA_VERSION, KEYS, INSTANCE, NAME, RATE_LIMIT_KEYS, RATE_LIMIT_SCOPES, METHODS, MAX_WINDOW
#   plugin_id, endpoints, rate_limits, metrics_poll_after, monthly_budget_micros, source (readers)
#   self.directory            config/plugins (tests point it elsewhere with directory=)
#   self.path(plugin_id)      config/plugins/<id>.yml (generated, gitignored).
#   self.defaults_path(plugin_id)  plugins/<id>/config.defaults.yml (shipped with the addon).
#   self.for(plugin_id)       The deployment file, else the defaults, else nil; cached until the file changes.
#   self.override!(plugin_id, config), self.clear_override!(plugin_id), self.clear_overrides!, self.clear_cache!
#                             Tests.
#   self.load(plugin_id, file, hosts:)  Parses and validates one file.
#   self.validate(data, defaults:, hosts:, private_hosts:)  Every problem, checked against defaults and hosts.
#   self.generate!(plugin_id, hosts:, legacy:, keys:, now:)  Writes the deployment file from the defaults.
#   self.set_credential!(plugin_id, key, value, keys:, now:)  Stores one credential, encrypted.
#   self.read_yaml(file), self.manifest_hosts(plugin_id), self.private_hosts
#   (private) endpoint_errors, endpoint_url_errors, credential_errors, rate_limit_errors, poll_errors,
#             seed (first-time migration from provider_* settings), merge, render, strip_header, write, blank?
#   initialize(plugin_id, data, source:)
#   credentials               Decrypted for this call only.
#   credential_status         { key => set? } without decrypting.
#   endpoint(name)
