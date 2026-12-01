# frozen_string_literal: true

# Labels for the composer (design specifications/05, Composer and independent
# publishing times; 06, One draft. Separate destinations).
module ComposerHelper
  # "3 destinations · 3 publish times · Instagram waits for resume"
  def composer_summary(composer)
    rows = composer.rows
    times = rows.filter_map { |row| row.target.due_at || row.local_at }.uniq.size
    paused = rows.map { |row| row.target.social_account }.select { |account| account.channel_queue&.paused? }
    parts = [pluralize(rows.size, "destination")]
    parts << pluralize(times, "publish time") if times.positive?
    parts << "#{paused.map { |account| platform_name(account) }.uniq.to_sentence} #{paused.one? ? 'waits' : 'wait'} for resume" if paused.any?
    parts.join(" · ")
  end
end

#
# ============================================================================
# GLOSSARY: ComposerHelper
# ============================================================================
#
# ComposerHelper (this file)
#   composer_summary(composer)  "3 destinations · 3 publish times · Instagram waits for resume"
