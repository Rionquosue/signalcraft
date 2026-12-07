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

  def initialize(workspace, query, limit: LIMIT, policy: nil)
    @workspace = workspace
    @query = query.to_s.strip
    @limit = limit
    @policy = policy
  end

  def valid? = @query.length >= MIN_LENGTH

  def results
    return Results.new(posts: [], media: [], accounts: [], products: []) unless valid?

    Results.new(posts: posts, media: media, accounts: accounts, products: products)
  end

  private

  def pattern = "%#{ActiveRecord::Base.sanitize_sql_like(@query)}%"

  # An Arel condition: `attribute` contains the query, ignoring case (and
  # accents when possible).
  def match(attribute)
    term = Arel::Nodes.build_quoted(pattern)
    if self.class.unaccent?
      Arel::Nodes::NamedFunction.new("unaccent", [attribute]).matches(Arel::Nodes::NamedFunction.new("unaccent", [term]))
    else
      attribute.matches(term)
    end
  end

  def posts
    overrides = PostTarget.where(workspace_id: @workspace.id).where(match(PostTarget.arel_table[:body_override])).select(:post_id)
    visible = (@policy&.posts || @workspace.posts).active
    visible.where(match(Post.arel_table[:body])).or(visible.where(id: overrides))
              .includes(post_targets: { social_account: :plugin }).order(updated_at: :desc).limit(@limit + 1).to_a
  end

  def media
    table = MediaAsset.arel_table
    alt = PostMedia.where(workspace_id: @workspace.id).where(match(PostMedia.arel_table[:alt_text]))
    alt = alt.where(post_id: @policy.posts.select(:id)) if @policy&.restricted?
    originals = (@policy&.media || @workspace.media_assets).where(kind: "original").where.not(state: "expired")
    originals.where(match(table[:library_path]).or(match(table[:original_filename]))).or(originals.where(id: alt.select(:media_asset_id)))
             .order(created_at: :desc).limit(@limit + 1).to_a
  end

  def accounts
    table = SocialAccount.arel_table
    (@policy&.accounts || @workspace.social_accounts).includes(:plugin).where(match(table[:display_name]).or(match(table[:handle])))
              .order(:display_name).limit(@limit + 1).to_a
  end

  def products
    return [] if @policy && !@policy.workspace_allowed?("view_finance")

    StoreProduct.joins(:store_account).includes(:store_account).where(workspace_id: @workspace.id)
                .where(match(StoreProduct.arel_table[:name])).order(:name).limit(@limit + 1).to_a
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
#   initialize(workspace, query, limit: LIMIT, policy: nil)
#   valid?
#   results
#   (private)
#   pattern
#   match(attribute)          An Arel condition: `attribute` contains the query, ignoring case (and accents when
#                             possible).
#   posts
#   media
#   accounts
#   products
