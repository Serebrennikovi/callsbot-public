# frozen_string_literal: true

class CreateScheduledCalls < ActiveRecord::Migration[7.2]
  def change
    create_table :scheduled_calls do |t|
      t.references :user, null: false, foreign_key: true
      t.references :room, null: false, foreign_key: true
      t.string :topic, null: false
      t.datetime :scheduled_at, null: false
      t.bigint :telegram_chat_id, null: false
      t.boolean :reminder_sent, default: false

      t.timestamps
    end

    add_index :scheduled_calls, [:scheduled_at, :reminder_sent]
  end
end
