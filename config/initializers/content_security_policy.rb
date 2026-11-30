# Be sure to restart your server when you modify this file.

# Strict content security policy (design specifications/02, Security and
# operations). Everything is served from this origin; nothing is loaded from
# third parties, and uploaded media is never trusted as page content.
Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self
    policy.font_src    :self, :data
    policy.img_src     :self, :data, :blob
    policy.media_src   :self, :blob
    policy.object_src  :none
    policy.script_src  :self
    policy.style_src   :self
    policy.connect_src :self
    policy.frame_ancestors :none
    policy.base_uri    :self
    policy.form_action :self
  end

  # A fresh random nonce per response for the importmap and Turbo's inline
  # script and progress-bar style (read from csp_meta_tag).
  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src style-src]
end
