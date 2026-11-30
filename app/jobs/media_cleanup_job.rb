# frozen_string_literal: true

# Daily media cleanup (config/recurring.yml): removes signed provider-fetch
# URLs a week after they expired (design specifications/08, retention).
class MediaCleanupJob < ApplicationJob
  queue_as :maintenance

  def perform
    SignedMediaUrl.cleanup!
  end
end
