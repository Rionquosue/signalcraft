# frozen_string_literal: true

# GET /r/{code} (design specifications/09, Redirect): logs the click and
# redirects to the link's destination. HEAD requests and unknown codes are
# not logged. No cookies are set.
class RedirectsController < ActionController::Base
  def show
    link = TrackedLink.active.includes(:social_account, :post_target).find_by(code: params[:code])
    response.headers["Cache-Control"] = "no-store"
    return head(:not_found) unless link

    unless request.head?
      Links::Clicks.record!(link, ip: request.remote_ip, user_agent: request.user_agent, accept: request.headers["Accept"],
                                  referrer: request.referer)
    end
    request.session_options[:skip] = true
    redirect_to link.redirect_url, allow_other_host: true, status: :found
  end
end

#
# ============================================================================
# GLOSSARY: RedirectsController
# ============================================================================
#
# RedirectsController (this file)
#   show
