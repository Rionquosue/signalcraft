# frozen_string_literal: true

# Re-encrypts every encrypted column with the newest primary key after a
# rotation (design specifications/02, Key rotation). Walks each model in
# batches and re-saves each row; safe to interrupt and run again.
class ReencryptCredentialsJob < ApplicationJob
  queue_as :maintenance

  def self.models
    Rails.application.eager_load!
    ApplicationRecord.descendants.select { |model| model.encrypted_attributes.present? }.sort_by(&:name)
  end

  def perform
    self.class.models.sum do |model|
      count = 0
      model.find_each do |record|
        record.encrypt
        count += 1
      end
      Rails.logger.info("[encryption] re-encrypted #{count} #{model.name} rows")
      count
    end
  end
end

#
# ============================================================================
# GLOSSARY: ReencryptCredentialsJob
# ============================================================================
#
# ReencryptCredentialsJob (this file)
#   self.models
#   perform
