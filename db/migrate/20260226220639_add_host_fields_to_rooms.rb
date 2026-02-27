class AddHostFieldsToRooms < ActiveRecord::Migration[7.2]
  def change
    add_reference :rooms, :host, foreign_key: { to_table: :users }, index: true, null: true
    add_column :rooms, :host_secret, :string
  end
end
