# frozen_string_literal: true

class Membership < ApplicationRecord
  ROLES = %w[owner editor viewer].freeze

  belongs_to :workspace
  belongs_to :user
  has_many :access_group_assignments, dependent: :delete_all
  has_many :access_groups, through: :access_group_assignments

  string_enum :role, ROLES

  validates :user_id, uniqueness: { scope: :workspace_id }
  validate :workspace_keeps_an_owner, on: :update, if: :will_save_change_to_role?
  before_destroy :ensure_not_last_owner

  def can_publish?
    owner? || editor?
  end

  private

  def other_owners_exist?
    Membership.owner.where(workspace_id: workspace_id).where.not(id: id).exists?
  end

  def workspace_keeps_an_owner
    return unless role_in_database == "owner" && !owner?

    errors.add(:role, "cannot be changed: a workspace needs at least one owner") unless other_owners_exist?
  end

  # Uses the saved role: an unsaved change (for example a rejected demotion)
  # must not let the last owner be removed.
  def ensure_not_last_owner
    return unless role_in_database == "owner" && !other_owners_exist?

    errors.add(:base, "A workspace needs at least one owner")
    throw :abort
  end
end

#
# ============================================================================
# GLOSSARY: Membership
# ============================================================================
#
# Membership (this file)
#   Associations              belongs_to :workspace, belongs_to :user, has_many :access_group_assignments,
#                             has_many :access_groups
#   ROLES
#   role (string_enum)
#   can_publish?
#   (private)
#   other_owners_exist?
#   workspace_keeps_an_owner
#   ensure_not_last_owner     Uses the saved role: an unsaved change (for example a rejected demotion) must not
#                             let the last owner be removed.
