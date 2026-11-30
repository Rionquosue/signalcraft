# frozen_string_literal: true

class PostMetricPoll < ApplicationRecord
  belongs_to :post_target

  string_enum :outcome, %w[ok unavailable error], prefix: true
end

#
# ============================================================================
# GLOSSARY: PostMetricPoll
# ============================================================================
#
# PostMetricPoll (this file)
#   Associations              belongs_to :post_target
#   outcome (string_enum)
