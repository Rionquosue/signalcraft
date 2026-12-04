# frozen_string_literal: true

# Runs the media library scan (design specifications/02, Library scan;
# config/recurring.yml), then asks for thumbnails that were never made.
class MediaLibraryScanJob < ApplicationJob
  queue_as :maintenance

  def perform
    summary = Media::LibraryScan.new.run.to_h
    Media.request_missing_thumbnails!
    summary
  end
end

#
# ============================================================================
# GLOSSARY: MediaLibraryScanJob
# ============================================================================
#
# MediaLibraryScanJob (this file)
#   perform
