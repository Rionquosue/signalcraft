# frozen_string_literal: true

module Media
  # Deletes remote jobs whose result is committed or abandoned, so orphaned
  # outputs do not occupy processor capacity (design specifications/02,
  # Validation, previews and processing; 03, Client recovery). Runs on every
  # media pass, which includes worker start.
  class RemoteCleanup
    def initialize(client: Media.client)
      @client = client
    end

    # Returns how many remote jobs are now known to be gone.
    def run(limit: 50)
      return 0 unless @client

      ProcessingRequest.remote_cleanup.order(:updated_at).limit(limit).count do |request|
        # 202 means removal is under way; the next pass confirms it with 204.
        next false if @client.delete(request.remote_job_id) == :deleting

        request.update_columns(remote_deleted_at: Time.current)
      rescue SignalCraft::FfmpegClient::Error
        false
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: Media::RemoteCleanup
# ============================================================================
#
# Media::RemoteCleanup (this file)
#   initialize(client: Media.client)
#   run(limit: 50)            Returns how many remote jobs are now known to be gone.
