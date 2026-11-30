# frozen_string_literal: true

module Accounts
  # Re-encrypts every encrypted column with the newest primary key after a
  # rotation (design specifications/02, Key rotation). Walks each model in
  # batches and re-saves each row; safe to interrupt and run again.
  module Reencryption
    module_function

    # Every model with encrypted attributes, by name.
    def models
      Rails.application.eager_load!
      ApplicationRecord.descendants.select { |model| model.encrypted_attributes.present? }.sort_by(&:name)
    end

    # Re-encrypts every row of every such model; returns the number of rows.
    def run
      models.sum do |model|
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
end

#
# ============================================================================
# GLOSSARY: Accounts::Reencryption
# ============================================================================
#
# Accounts::Reencryption (this file)
#   models                    Every model with encrypted attributes, by name.
#   run                       Re-encrypts every row of every such model; returns the number of rows.
