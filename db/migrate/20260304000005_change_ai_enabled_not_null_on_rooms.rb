# frozen_string_literal: true

class ChangeAiEnabledNotNullOnRooms < ActiveRecord::Migration[7.2]
  def up
    # Fill any NULL values with the default before adding NOT NULL constraint
    change_column_null :rooms, :ai_enabled, false, true
  end

  def down
    change_column_null :rooms, :ai_enabled, true
  end
end
