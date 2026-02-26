class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # CSRF protection: Set SameSite=Strict on session cookies to prevent cross-origin token requests
  # This prevents CSRF attacks on JSON API endpoints that use protect_from_forgery with: :null_session
  # See CLB-T007 review: "INTEGRATION: CSRF protection disabled creates CSRF attack vector"
  before_action :set_samesite_cookie_policy

  private

  def set_samesite_cookie_policy
    # Rails 7.1+ respects this setting for session cookies
    # SameSite=Strict prevents cookies from being sent in cross-origin requests
    # This blocks the attack vector where evil.com tries to fetch tokens using user's cookies
    request.session_options[:same_site] = :strict
  end
end
