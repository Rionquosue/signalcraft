# frozen_string_literal: true

# Top-bar search (design specifications/11-7): posts, media, accounts and
# store products of one workspace, matched case-insensitively anywhere in
# the field (and accent-insensitively where the unaccent extension is
# installed). Each group is one query with a limit.
class Search
  LIMIT = 20
  MIN_LENGTH = 2

  Results = Struct.new(:posts, :media, :accounts, :products, keyword_init: true) do
    def empty? = to_h.values.all?(&:empty?)
  end

  def self.unaccent?
    return @unaccent if defined?(@unaccent)

    @unaccent = ActiveRecord::Base.connection.select_value("SELECT 1 FROM pg_extension WHERE extname = 'unaccent'").present?
  end

  def initialize(workspace, query, limit: LIMIT)
    @workspace = workspace
    @query = query.to_s.strip
    @limit = limit
  end

  def valid? = @query.length >= MIN_LENGTH

  def results
    return Results.new(posts: [], media: [], accounts: [], products: []) unless valid?

    Results.new(posts: posts, media: media, accounts: accounts, products: products)
  end

  private

  def pattern = "%#{ActiveRecord::Base.sanitize_sql_like(@query)}%"

  # "column ILIKE :q", accent-insensitive when possible.
  def match(column)
    self.class.unaccent? ? "unaccent(#{column}) ILIKE unaccent(:q)" : "#{column} ILIKE :q"
  end

  def posts
    overrides = PostTarget.where(workspace_id: @workspace.id).where(match("post_targets.body_override"), q: pattern).select(:post_id)
    @workspace.posts.active.where(match("posts.body"), q: pattern).or(@workspace.posts.active.where(id: overrides))
              .includes(post_targets: { social_account: :plugin }).order(updated_at: :desc).limit(@limit + 1).to_a
  end

  def media
    alt = PostMedia.where(workspace_id: @workspace.id).where(match("post_media.alt_text"), q: pattern).select(:media_asset_id)
    @workspace.media_assets.where(kind: "original").where.not(state: "expired")
              .where("#{match('media_assets.library_path')} OR #{match('media_assets.original_filename')}", q: pattern)
              .or(@workspace.media_assets.where(kind: "original", id: alt))
              .order(created_at: :desc).limit(@limit + 1).to_a
  end

  def accounts
    @workspace.social_accounts.includes(:plugin)
              .where("#{match('social_accounts.display_name')} OR #{match('social_accounts.handle')}", q: pattern)
              .order(:display_name).limit(@limit + 1).to_a
  end

  def products
    StoreProduct.joins(:store_account).includes(:store_account).where(workspace_id: @workspace.id)
                .where(match("store_products.name"), q: pattern).order(:name).limit(@limit + 1).to_a
  end
end

#
# ============================================================================
# GLOSSARY: Search
# ============================================================================
#
# Search (this file)
#   LIMIT
#   MIN_LENGTH
#   Results (posts, media, accounts, products)
#   empty?
#   self.unaccent?
#   initialize(workspace, query, limit: LIMIT)
#   valid?
#   results
#   (private)
#   pattern
#   match(column)             "column ILIKE :q", accent-insensitive when possible.
#   posts
#   media
#   accounts
#   products
