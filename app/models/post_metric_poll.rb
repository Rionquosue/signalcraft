# frozen_string_literal: true

class PostMetricPoll < ApplicationRecord
  belongs_to :post_target

  string_enum :outcome, %w[ok unavailable error], prefix: true
end
