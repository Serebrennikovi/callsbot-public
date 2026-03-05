class CreateCallSummaries < ActiveRecord::Migration[7.2]
  def change
    create_table :call_summaries do |t|
      t.references :room, null: false, foreign_key: true, index: { unique: true }
      t.text :summary_text, null: false
      t.text :transcript_text

      t.timestamps
    end
  end
end
