# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[7.2].define(version: 2026_03_06_100001) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "plpgsql"

  create_table "call_summaries", force: :cascade do |t|
    t.bigint "room_id", null: false
    t.text "summary_text"
    t.text "transcript_text"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "delivered_at"
    t.index ["room_id"], name: "index_call_summaries_on_room_id", unique: true
  end

  create_table "rooms", force: :cascade do |t|
    t.string "room_name", null: false
    t.string "status", default: "active"
    t.string "topic"
    t.datetime "ended_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "host_id"
    t.string "host_secret"
    t.boolean "ai_enabled", default: true, null: false
    t.index ["host_id"], name: "index_rooms_on_host_id"
    t.index ["room_name"], name: "index_rooms_on_room_name", unique: true
  end

  create_table "scheduled_calls", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "room_id", null: false
    t.string "topic", null: false
    t.datetime "scheduled_at", null: false
    t.bigint "telegram_chat_id", null: false
    t.boolean "reminder_sent", default: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["room_id"], name: "index_scheduled_calls_on_room_id"
    t.index ["scheduled_at", "reminder_sent"], name: "index_scheduled_calls_on_scheduled_at_and_reminder_sent"
    t.index ["user_id"], name: "index_scheduled_calls_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.bigint "telegram_id", null: false
    t.string "telegram_username"
    t.string "name", null: false
    t.string "role", default: "member"
    t.string "language_code", default: "en"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["telegram_id"], name: "index_users_on_telegram_id", unique: true
  end

  add_foreign_key "call_summaries", "rooms"
  add_foreign_key "rooms", "users", column: "host_id"
  add_foreign_key "scheduled_calls", "rooms"
  add_foreign_key "scheduled_calls", "users"
end
