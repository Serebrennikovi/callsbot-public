# frozen_string_literal: true

class CreateUsers < ActiveRecord::Migration[7.2]
  def change
    create_table :users do |t|
      t.bigint :telegram_id, null: false
      t.string :telegram_username
      t.string :name, null: false
      t.string :role, default: "member"
      t.string :language_code, default: "en"

      t.timestamps
    end

    add_index :users, :telegram_id, unique: true
  end
end
