# frozen_string_literal: true

# Daily cleanup (config/recurring.yml): signed provider-fetch URLs a week
# after they expired (08, retention), raw link clicks after the retention
# period and visitor-digest secrets after 48 hours (09, Privacy).
class MediaCleanupJob < ApplicationJob
  queue_as :maintenance

  def perform
    SignedMediaUrl.cleanup!
    Links::Clicks.cleanup!
    VisitorDigestSecret.cleanup!
  end
end

#
# ============================================================================
# GLOSSARY: MediaCleanupJob
# ============================================================================
#
# MediaCleanupJob (this file)
#   perform
