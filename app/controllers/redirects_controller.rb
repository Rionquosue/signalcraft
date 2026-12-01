# frozen_string_literal: true

# GET /r/{code} (design specifications/09, Redirect): logs the click and
# redirects to the link's destination. HEAD requests and unknown codes are
# not logged. No cookies are set.
class RedirectsController < ActionController::Base
  def show
    request.session_options[:skip] = true
    link = TrackedLink.includes(:social_account, :post_target).find_by(code: params[:code])
    response.headers["Cache-Control"] = "no-store"
    return head(:not_found) unless link
    # A removed profile link stops redirecting; its clicks are kept (11-1).
    return render(plain: "This link no longer redirects.", status: :gone) if link.disabled_at

    unless request.head?
      Links::Clicks.record!(link, ip: request.remote_ip, user_agent: request.user_agent, accept: request.headers["Accept"],
                                  referrer: request.referer)
    end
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
