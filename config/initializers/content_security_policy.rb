# Be sure to restart your server when you modify this file.

# Define an application-wide content security policy.
# See the Securing Rails Applications Guide for more information:
# https://guides.rubyonrails.org/security.html#content-security-policy-header

# IMPORTANT: Video room components (app/javascript/entrypoints/room.js) use
# inline styles for React component styling. If you enable CSP, you must either:
# 1. Include 'unsafe-inline' in style-src directive, OR
# 2. Use nonces for inline styles (configure nonce_directives below), OR
# 3. Extract all inline styles to CSS files (significant refactoring)
#
# The video room page uses:
# - RoomPlaceholder component with inline styles
# - ErrorDisplay component with inline styles
# - Error fallback HTML with inline styles (catch block in initRoom)
#
# CRITICAL: LiveKit WebSocket connection (VideoRoom.jsx)
# When enabling CSP, you MUST add connect-src directive to allow WebSocket
# connections to your LiveKit server:
#   policy.connect_src :self, ENV["LIVEKIT_WS_URL"]
# Without this, browser will block wss:// connections and video calls will fail.
# Example: policy.connect_src :self, "wss://livekit.example.com"

# Rails.application.configure do
#   config.content_security_policy do |policy|
#     policy.default_src :self, :https
#     policy.font_src    :self, :https, :data
#     policy.img_src     :self, :https, :data
#     policy.object_src  :none
#     policy.script_src  :self, :https
#     # NOTE: Include :unsafe_inline for video room React components
#     # or use nonces (see nonce_directives below)
#     policy.style_src   :self, :https, :unsafe_inline
#     # Specify URI for violation reports
#     # policy.report_uri "/csp-violation-report-endpoint"
#   end
#
#   # Generate session nonces for permitted importmap, inline scripts, and inline styles.
#   config.content_security_policy_nonce_generator = ->(request) { request.session.id.to_s }
#   config.content_security_policy_nonce_directives = %w(script-src style-src)
#
#   # Report violations without enforcing the policy.
#   # config.content_security_policy_report_only = true
# end
