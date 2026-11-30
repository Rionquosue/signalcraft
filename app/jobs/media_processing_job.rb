# frozen_string_literal: true

# Recurring media pass (config/recurring.yml): advances due FFmpeg
# processing requests, deletes finished remote jobs and removes abandoned
# uploads. Requests are claimed with a lease, so overlapping runs are
# harmless.
class MediaProcessingJob < ApplicationJob
  queue_as :media

  def perform
    Media::Processor.new.run
    Media::RemoteCleanup.new.run
    Media::Uploads.expire!
  end
end

#
# ============================================================================
# GLOSSARY: MediaProcessingJob
# ============================================================================
#
# MediaProcessingJob (this file)
#   perform
