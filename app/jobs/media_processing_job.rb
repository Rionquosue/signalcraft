# frozen_string_literal: true

# Recurring media pass (config/recurring.yml): advances due FFmpeg
# processing requests and deletes finished remote jobs. Requests are claimed
# with a lease, so overlapping runs are harmless.
class MediaProcessingJob < ApplicationJob
  queue_as :media

  def perform
    Media::Processor.new.run
    Media::RemoteCleanup.new.run
  end
end
