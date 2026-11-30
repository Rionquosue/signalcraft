# frozen_string_literal: true

# Recurring store import (config/recurring.yml; design specifications/09).
class StoreImportJob < ApplicationJob
  queue_as :stores

  def perform
    Stores::Importer.due.find_each { |store| Stores::Importer.new(store).run }
  end
end

#
# ============================================================================
# GLOSSARY: StoreImportJob
# ============================================================================
#
# StoreImportJob (this file)
#   perform
