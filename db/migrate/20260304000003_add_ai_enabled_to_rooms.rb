# frozen_string_literal: true

class AddAiEnabledToRooms < ActiveRecord::Migration[7.2]
  def change
    add_column :rooms, :ai_enabled, :boolean, default: true
  end
end
