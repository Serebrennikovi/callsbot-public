# frozen_string_literal: true

class LogsController < ApplicationController
  skip_before_action :verify_authenticity_token

  def create
    level = params[:level] || 'error'
    message = params[:message] || 'No message'
    stack = params[:stack]

    log_entry = "[CLIENT #{level.upcase}] #{message}"
    log_entry += "\nStack: #{stack}" if stack.present?

    case level
    when 'error'
      Rails.logger.error(log_entry)
    when 'warn'
      Rails.logger.warn(log_entry)
    else
      Rails.logger.info(log_entry)
    end

    head :no_content
  end
end
