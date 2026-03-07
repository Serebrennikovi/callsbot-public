# frozen_string_literal: true

class CallSummary < ApplicationRecord
  belongs_to :room

  validates :room_id, uniqueness: true
end
