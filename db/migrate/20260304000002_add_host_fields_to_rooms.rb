# frozen_string_literal: true

class AddHostFieldsToRooms < ActiveRecord::Migration[7.2]
  def change
    add_reference :rooms, :host, foreign_key: { to_table: :users }, null: true
    add_column :rooms, :host_secret, :string
  end
end
