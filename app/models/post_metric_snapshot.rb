# frozen_string_literal: true

class PostMetricSnapshot < ApplicationRecord
  self.primary_key = %i[post_target_id metric_key captured_at]

  belongs_to :post_target

  string_enum :metric_key, SignalCraft::SocialPublisher::METRIC_KEYS, prefix: :metric
end
