# frozen_string_literal: true

class AccessGroupAssignment < ApplicationRecord
  belongs_to :access_group
  belongs_to :membership
  belongs_to :workspace
end

# GLOSSARY: AccessGroupAssignment
#   Associates workspace memberships with their groups.
#   Associations  belongs_to :access_group, belongs_to :membership, belongs_to :workspace
