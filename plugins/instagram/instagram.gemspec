# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = "instagram"
  spec.version = "1.0.0"
  spec.summary = "Instagram social addon for SignalCraft"
  spec.authors = ["SignalCraft"]
  spec.license = "Nonstandard"
  spec.files = Dir["lib/**/*.rb", "signalcraft_plugin.yml", "config.defaults.yml"]
  spec.require_paths = ["lib"]
  spec.required_ruby_version = ">= 3.3"
end
