# frozen_string_literal: true

class DeliverSummaryJob < ApplicationJob
  queue_as :default

  # Implemented in CLB-T024. Placeholder to allow enqueueing from CLB-T023.
  def perform(_summary_id)
  end
end
