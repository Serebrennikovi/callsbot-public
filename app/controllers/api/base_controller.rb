# frozen_string_literal: true

module Api
  class BaseController < ApplicationController
    # Skip CSRF verification for JSON API endpoints
    protect_from_forgery with: :null_session

    private

    def authenticate_internal!
      expected_secret = ENV["INTERNAL_SECRET"].to_s
      provided_secret = request.headers["X-Internal-Secret"].to_s

      authorized = expected_secret.present? &&
                   provided_secret.present? &&
                   ActiveSupport::SecurityUtils.secure_compare(provided_secret, expected_secret)

      return if authorized

      render json: { error: "Unauthorized" }, status: :unauthorized
    end
  end
end
