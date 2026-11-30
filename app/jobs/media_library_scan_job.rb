# frozen_string_literal: true

# Runs the media library scan (design specifications/02, Library scan;
# config/recurring.yml).
class MediaLibraryScanJob < ApplicationJob
  queue_as :maintenance

  def perform = Media::LibraryScan.new.run.to_h
end

#
# ============================================================================
# GLOSSARY: MediaLibraryScanJob
# ============================================================================
#
# MediaLibraryScanJob (this file)
#   perform
