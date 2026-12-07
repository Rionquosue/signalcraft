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
