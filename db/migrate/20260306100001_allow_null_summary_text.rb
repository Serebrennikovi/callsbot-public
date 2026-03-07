# frozen_string_literal: true

class AllowNullSummaryText < ActiveRecord::Migration[7.2]
  def change
    change_column_null :call_summaries, :summary_text, true
  end
end
