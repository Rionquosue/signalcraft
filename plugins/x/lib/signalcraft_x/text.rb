# frozen_string_literal: true

module SignalcraftX
  # Post length as X counts it (twitter-text weighting): most scripts count
  # 1, characters outside the light ranges (CJK, emoji) count 2, and every
  # link counts 23, against a limit of 280.
  module Text
    LIMIT = 280
    URL_WEIGHT = 23
    URL = %r{https?://[^\s<>"']+}i
    LIGHT = [0..4351, 8192..8205, 8208..8223, 8242..8247].freeze

    module_function

    def weighted_length(text)
      urls = text.scan(URL).size
      text.gsub(URL, "").each_grapheme_cluster.sum { |cluster| light?(cluster.codepoints.first) ? 1 : 2 } +
        (urls * URL_WEIGHT)
    end

    def links?(text) = text.match?(URL)

    def light?(codepoint) = LIGHT.any? { |range| range.cover?(codepoint) }
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftX::Text
# ============================================================================
#
# SignalcraftX::Text (this file)
#   LIMIT
#   URL_WEIGHT
#   URL
#   LIGHT
#   weighted_length(text)
#   links?(text)
#   light?(codepoint)
