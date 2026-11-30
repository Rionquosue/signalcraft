# frozen_string_literal: true

# Daily reference rates, units of currency per 1 EUR (design specifications/09).
class FxRate < ApplicationRecord
  self.primary_key = %i[currency rate_date]
end

#
# ============================================================================
# GLOSSARY: FxRate
# ============================================================================
#
# FxRate (this file)
#   (no methods)              Daily reference rates, units of currency per 1 EUR (design specifications/09).
