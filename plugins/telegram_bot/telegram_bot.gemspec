# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = "telegram_bot"
  spec.version = "1.0.0"
  spec.summary = "Telegram (your bot relay) social addon for SignalCraft"
  spec.authors = ["SignalCraft"]
  spec.license = "Nonstandard"
  spec.files = Dir["lib/**/*.rb", "signalcraft_plugin.yml"]
  spec.require_paths = ["lib"]
  spec.required_ruby_version = ">= 3.3"
end
