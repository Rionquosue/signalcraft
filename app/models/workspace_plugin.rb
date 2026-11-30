# frozen_string_literal: true

# A workspace's enablement and settings for one installed addon. Settings
# follow the addon's declarative descriptors (design specifications/04,
# OAuth, webhooks and lifecycle: boolean, enum, string, integer, decimal and
# secret fields); secret values are encrypted inside the settings document.
class WorkspacePlugin < ApplicationRecord
  self.primary_key = %i[workspace_id plugin_id]

  belongs_to :workspace
  belongs_to :plugin, inverse_of: :workspace_plugins
  belongs_to :enabler, class_name: "User", foreign_key: :enabled_by, optional: true

  scope :enabled, -> { where(enabled: true) }

  class InvalidSettings < StandardError
    attr_reader :errors

    def initialize(errors)
      @errors = errors
      super(errors.join(" "))
    end
  end

  def self.for(workspace, plugin)
    find_or_initialize_by(workspace: workspace, plugin: plugin) { |record| record.settings_schema_version = 1 }
  end

  def descriptors = Array(plugin.manifest["settings"])

  # Settings with defaults filled in and secrets decrypted, for addon calls only.
  def resolved_settings
    descriptors.to_h do |field|
      value = settings.fetch(field["key"], field["default"])
      value = self.class.decrypt(value) if field["type"] == "secret" && value
      [field["key"], value]
    end
  end

  # Whether a secret setting has a stored value (never shown again).
  def secret_set?(key) = settings[key].present?

  # Validates and stores submitted values. A blank secret keeps the stored
  # one; a blank optional field returns to its default.
  def update_settings!(submitted, by:)
    errors = []
    values = settings.dup
    descriptors.each do |field|
      key = field["key"]
      raw = submitted[key]
      next if field["type"] == "secret" && raw.blank?
      next values.delete(key) if raw.blank? && field["type"] != "boolean"

      value, error = coerce(field, raw)
      error ? errors << "#{field['label'] || key.humanize} #{error}" : values[key] = value
    end
    raise InvalidSettings, errors if errors.any?

    update!(settings: values, updated_at: Time.current)
    AuditEvent.record!(action: "plugin.settings_updated", actor: by, workspace: workspace, subject: plugin,
                       details: { plugin_id: plugin_id, keys: descriptors.map { |field| field["key"] } })
  end

  # [value, error message]
  def coerce(field, raw)
    text = raw.to_s.strip
    case field["type"]
    when "secret" then [self.class.encrypt(text), nil]
    when "boolean" then [ActiveModel::Type::Boolean.new.cast(raw) || false, nil]
    when "integer"
      (number = Integer(text, 10, exception: false)) ? [number, nil] : [nil, "must be a whole number."]
    when "decimal"
      (number = Float(text, exception: false))&.finite? ? [number, nil] : [nil, "must be a number."]
    when "enum"
      allowed = Array(field["values"])
      allowed.empty? || allowed.include?(text) ? [text, nil] : [nil, "must be one of #{allowed.join(', ')}."]
    else
      text.length > 2000 ? [nil, "is too long."] : [text, nil]
    end
  end

  def self.encrypt(value) = ActiveRecord::Encryption.encryptor.encrypt(value)

  def self.decrypt(value)
    ActiveRecord::Encryption.encryptor.decrypt(value)
  rescue ActiveRecord::Encryption::Errors::Base
    nil
  end
end

#
# ============================================================================
# GLOSSARY: WorkspacePlugin
# ============================================================================
#
# WorkspacePlugin (this file)
#   Associations              belongs_to :workspace, belongs_to :plugin, belongs_to :enabler
#   enabled (scope)
#   self.for(workspace, plugin)
#   descriptors
#   resolved_settings         Settings with defaults filled in and secrets decrypted, for addon calls only.
#   secret_set?(key)          Whether a secret setting has a stored value (never shown again).
#   update_settings!(submitted, by:)  Validates and stores submitted values.
#   coerce(field, raw)        [value, error message]
#   self.encrypt(value)
#   self.decrypt(value)
#
# WorkspacePlugin::InvalidSettings
#   errors (readers)
#   initialize(errors)
