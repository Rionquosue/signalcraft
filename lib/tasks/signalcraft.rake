# frozen_string_literal: true

namespace :signalcraft do
  namespace :plugins do
    desc "Record addons from the plugins directory in the database"
    task sync: :environment do
      result = PluginRegistrySync.call
      puts "Addons loaded: #{result.loaded.join(', ').presence || 'none'}"
      puts "Addons failed: #{result.failed.join(', ')}" if result.failed.any?
      puts "Addons missing: #{result.missing.join(', ')}" if result.missing.any?
    end

    desc "Write config/plugins/<id>.yml for each addon from its config.defaults.yml (the migrate role runs this)"
    task :config do
      require_relative "../signal_craft"
      require_relative "../signal_craft/plugins/config"
      config = SignalCraft::Plugins::Config
      settings = SignalCraft.load_settings!
      Dir[SignalCraft.plugins_dir.join("*", config::DEFAULTS_FILE).to_s].sort.each do |defaults|
        id = File.basename(File.dirname(defaults))
        status = config.generate!(id, hosts: config.manifest_hosts(id), legacy: settings)
        puts "#{status.to_s.ljust(9)} #{config.path(id)}"
      rescue config::Invalid, SignalCraft::Plugins::SecretBox::Error => e
        # Like a manifest problem, this stops only that addon, not the deployment.
        warn "problem   #{e.message}"
      end
    end

    desc 'Set one of an addon\'s app credentials, encrypted (reads the value from standard input): ' \
         'bin/rails "signalcraft:plugins:credential[x,client_secret]"'
    task :credential, [:plugin_id, :key] do |_task, args|
      require "io/console"
      require_relative "../signal_craft"
      require_relative "../signal_craft/plugins/config"
      abort 'Usage: bin/rails "signalcraft:plugins:credential[PLUGIN_ID,KEY]" (the value is read from standard input)' unless args[:plugin_id] && args[:key]

      SignalCraft.load_settings!
      # Never taken as an argument, so it stays out of shell history and process lists.
      value = $stdin.tty? ? $stdin.getpass("#{args[:plugin_id]} #{args[:key]} (empty to clear): ") : $stdin.read.to_s.chomp
      SignalCraft::Plugins::Config.set_credential!(args[:plugin_id], args[:key], value)
      puts "#{value.empty? ? 'Cleared' : 'Saved'} #{args[:plugin_id]} #{args[:key]} in #{SignalCraft::Plugins::Config.path(args[:plugin_id])}."
    rescue SignalCraft::Plugins::Config::Invalid => e
      abort e.message
    end

    desc "Write plugins/.lock.json (run at image build)"
    task :lock do
      require_relative "../signal_craft"
      require_relative "../signal_craft/plugins/lock"
      SignalCraft::Plugins::Lock.write(SignalCraft.plugins_dir)
      puts "Wrote #{SignalCraft.plugins_dir.join(SignalCraft::Plugins::Lock::FILE)}"
    end
  end

  desc "Validate operator configuration and print it with secrets redacted"
  task :check_config do
    require_relative "../signal_craft"
    settings = SignalCraft.load_settings!
    settings.to_h.each { |key, value| puts "#{key}: #{value.inspect}" }
  end
end

namespace :test do
  desc "Run framework-independent tests in test/lib"
  task :lib do
    files = Dir[File.expand_path("../../test/lib/**/*_test.rb", __dir__)]
    ruby "-Ilib -Itest -e 'ARGV.each { |f| require f }' #{files.join(' ')}"
  end
end

namespace :signalcraft do
  desc "Re-encrypt stored credentials with the newest encryption key (after appending a key)"
  task reencrypt: :environment do
    puts "Re-encrypted #{ReencryptCredentialsJob.perform_now} rows."
  end

  desc "Recompute customer email digests (after the application's secret changes; 11-12)"
  task redigest_customers: :environment do
    count = 0
    Customer.where.not(email_digest: nil).find_each do |customer|
      customer.update_columns(email_digest: Customer.digest(customer.email))
      count += 1
    end
    puts "Recomputed #{count} customer email digests."
  end
end

namespace :signalcraft do
  desc "Grant or revoke server administrator access for a user UUID"
  task :server_admin, [:user_id, :operation] => :environment do |_task, args|
    unless args[:user_id].present? && %w[grant revoke].include?(args[:operation])
      abort 'Usage: bin/rails "signalcraft:server_admin[USER_UUID,grant|revoke]"'
    end

    user = User.find(args[:user_id])
    enabled = args[:operation] == "grant"
    user.with_lock do
      if user.server_admin? != enabled
        user.update!(server_admin: enabled)
        AuditEvent.record!(action: enabled ? "server_admin.granted" : "server_admin.revoked", subject: user)
      end
    end
    puts "Server administrator access for #{user.id}: #{enabled ? 'enabled' : 'disabled'}"
  end
end
