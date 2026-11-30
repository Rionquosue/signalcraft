# frozen_string_literal: true

module SignalcraftItchIo
  # Parses itch.io's formatted prices ("$1.00", "1,50 €", "¥500") into minor
  # units for the purchase's currency (02-7, Price parsing). Anything it
  # cannot read is an error, never zero.
  module Price
    class Unparseable < StandardError; end

    ZERO_DECIMAL = %w[JPY KRW VND CLP ISK HUF TWD UGX].freeze

    module_function

    def minor(text, currency)
      digits = text.to_s.gsub(/[^\d.,]/, "")
      raise Unparseable, "price #{text.inspect}" unless digits.match?(/\d/)

      exponent = ZERO_DECIMAL.include?(currency.to_s.upcase) ? 0 : 2
      whole, fraction = split(digits, exponent)
      raise Unparseable, "price #{text.inspect}" unless whole.match?(/\A\d+\z/) && fraction.match?(/\A\d*\z/) && fraction.length <= exponent

      (whole.to_i * (10**exponent)) + fraction.ljust(exponent, "0").to_i
    end

    # The last separator is the decimal point only when followed by the
    # currency's number of decimals; every other separator groups thousands.
    def split(digits, exponent)
      last = digits.rindex(/[.,]/)
      if last && exponent.positive? && digits.length - last - 1 == exponent
        [digits[0...last].delete(".,"), digits[(last + 1)..]]
      else
        [digits.delete(".,"), ""]
      end
    end
  end
end

#
# ============================================================================
# GLOSSARY: SignalcraftItchIo::Price
# ============================================================================
#
# SignalcraftItchIo::Price (this file)
#   ZERO_DECIMAL
#   minor(text, currency)
#   split(digits, exponent)   The last separator is the decimal point only when followed by the currency's
#                             number of decimals; every other separator groups thousands.
