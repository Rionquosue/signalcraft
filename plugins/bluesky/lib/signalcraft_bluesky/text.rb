# frozen_string_literal: true

module SignalcraftBluesky
  # Post text rules (design specifications/02-5, Publishing): length in
  # graphemes and bytes, and links as rich-text facets with UTF-8 byte offsets.
  module Text
    MAX_GRAPHEMES = 300
    MAX_BYTES = 3000
    URL = %r{https?://[^\s<>"'`]+}i
    # Punctuation that usually ends a sentence rather than a URL.
    TRAILING = /[.,;:!?)\]}'"]+\z/

    module_function

    def graphemes(text) = text.grapheme_clusters.length

    def problems(text)
      problems = []
      problems << "Bluesky posts can be at most #{MAX_GRAPHEMES} characters." if graphemes(text) > MAX_GRAPHEMES
      problems << "Bluesky posts can be at most #{MAX_BYTES} bytes." if text.bytesize > MAX_BYTES
      problems
    end

    # app.bsky.richtext.facet entries for every URL in the text.
    def link_facets(text)
      facets = []
      text.to_enum(:scan, URL).each do
        match = Regexp.last_match
        url = match[0].sub(TRAILING, "")
        start = text[0...match.begin(0)].bytesize
        facets << {
          "index" => { "byteStart" => start, "byteEnd" => start + url.bytesize },
          "features" => [{ "$type" => "app.bsky.richtext.facet#link", "uri" => url }]
        }
      end
      facets
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftBluesky::Text
# ============================================================================
#
# SignalcraftBluesky::Text (this file)
#   MAX_GRAPHEMES
#   MAX_BYTES
#   URL
#   TRAILING                  Punctuation that usually ends a sentence rather than a URL.
#   graphemes(text)
#   problems(text)
#   link_facets(text)         app.bsky.richtext.facet entries for every URL in the text.
