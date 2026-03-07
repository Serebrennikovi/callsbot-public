# frozen_string_literal: true

class AddDeliveredAtToCallSummaries < ActiveRecord::Migration[7.2]
  def change
    add_column :call_summaries, :delivered_at, :datetime
  end
end
