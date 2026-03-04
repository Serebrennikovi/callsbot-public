# frozen_string_literal: true

require "cgi"

# Periodic job to send Telegram reminders 10 minutes before scheduled calls.
# Runs every minute via sidekiq-cron.
#
# Race condition protection: wraps the entire perform in a transaction so that
# FOR UPDATE SKIP LOCKED holds the row locks until commit — not just until pluck.
# This prevents concurrent workers from picking up the same rows.
#
# Reminder is marked sent ONLY after successful Telegram delivery.
# On Telegram error, reminder_sent stays false and the next cron cycle retries.
# On DB error (update! raises), the transaction rolls back and Sidekiq retries the job.
class SendReminderJob < ApplicationJob
  queue_as :default

  REMINDER_WINDOW = 10.minutes

  def perform
    ScheduledCall.transaction do
      # Step 1: Lock eligible rows using SKIP LOCKED.
      # lock() and includes() are incompatible in ActiveRecord — pluck IDs first.
      # Transaction ensures FOR UPDATE holds until commit, preventing race conditions.
      ids = ScheduledCall
              .joins(:room)
              .where(rooms: { status: "active" })
              .where(reminder_sent: false)
              .where(scheduled_at: Time.current..REMINDER_WINDOW.from_now)
              .lock("FOR UPDATE SKIP LOCKED")
              .pluck(:id)

      return if ids.empty?

      # Step 2: Load with associations to prevent N+1 queries.
      # Re-check reminder_sent: false in case another worker committed between steps.
      scheduled_calls = ScheduledCall.includes(:room, :user).where(id: ids, reminder_sent: false)

      bot = TelegramBotService.new
      scheduled_calls.each do |sc|
        # SAVEPOINT per record: a DB error on one record rolls back only that record,
        # not the entire batch. Other records keep their reminder_sent = true.
        begin
          ScheduledCall.transaction(requires_new: true) do
            send_reminder(bot, sc)
          end
        rescue => e
          Rails.logger.error("[SendReminderJob] DB error for ScheduledCall##{sc.id}: #{e.message}")
        end
      end
    end
  end

  private

  def send_reminder(bot, sc)
    room = sc.room
    # CGI.escapeHTML prevents Telegram HTML parse errors when topic contains <, >, &
    text = "⏰ Reminder: #{CGI.escapeHTML(sc.topic)} starts in 10 minutes!"
    markup = bot.build_room_buttons(
      room,
      host_secret: room.host_secret,
      scheduled_at: sc.scheduled_at
    )

    begin
      bot.send_message(chat_id: sc.telegram_chat_id, text: text, reply_markup: markup)
    rescue => e
      Rails.logger.error("[SendReminderJob] Failed reminder for ScheduledCall##{sc.id}: #{e.message}")
      return # Leave reminder_sent: false — next cron cycle retries
    end

    # Mark sent ONLY after successful Telegram delivery.
    # update! (not update_column) so that updated_at is stamped and DB errors propagate
    # to trigger transaction rollback + Sidekiq retry.
    sc.update!(reminder_sent: true)
  end
end
