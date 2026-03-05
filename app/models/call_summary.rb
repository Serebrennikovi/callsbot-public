# frozen_string_literal: true

class CallSummary < ApplicationRecord
  belongs_to :room

  validates :room_id, presence: true, uniqueness: true
  validates :summary_text, presence: true
end
