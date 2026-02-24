class CreateRooms < ActiveRecord::Migration[7.2]
  def change
    create_table :rooms do |t|
      t.string :room_name, null: false
      t.string :status, default: "active"
      t.string :topic
      t.datetime :ended_at

      t.timestamps
    end
    add_index :rooms, :room_name, unique: true
  end
end
