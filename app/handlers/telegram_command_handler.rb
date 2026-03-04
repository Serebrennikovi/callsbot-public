# frozen_string_literal: true

# Stub: full implementation in CLB-T015
# Provides no-op handle/handle_callback so TelegramWebhooksController compiles
# and routing tests pass before the real handler is built.
class TelegramCommandHandler
  def handle(message)
    # no-op
  end

  def handle_callback(callback_query)
    # no-op
  end
end
