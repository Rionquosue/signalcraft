# frozen_string_literal: true

class MediaFingerprint < ApplicationRecord
  belongs_to :workspace

  def self.expand(workspace_id, hashes)
    (hashes + neighbors(workspace_id, hashes).values.flatten).uniq
  end

  def self.neighbors(workspace_id, hashes)
    result = Hash.new { |map, key| map[key] = [] }
    return result if hashes.empty?

    scope = where(workspace_id: workspace_id)
    scope.where(sha256: hashes).pluck(:sha256, :similar_hashes).each { |hash, near| result[hash] |= near }
    scope.where("similar_hashes && ARRAY[?]::text[]", hashes).limit(100).pluck(:sha256, :similar_hashes).each do |hash, near|
      (near & hashes).each { |source| result[source] |= [hash] }
    end
    result
  end
end

# GLOSSARY: MediaFingerprint
#   Associations                     belongs_to :workspace
#   expand(workspace_id, hashes)     Adds bounded similarity matches to the source hashes.
#   neighbors(workspace_id, hashes)  Resolves both directions of a stored match.
