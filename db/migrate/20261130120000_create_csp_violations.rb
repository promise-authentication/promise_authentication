class CreateCspViolations < ActiveRecord::Migration[8.0]
  def change
    create_table :csp_violations do |t|
      t.date :day, null: false
      t.string :directive, null: false
      t.string :blocked, null: false
      t.string :document_path, null: false
      t.string :source, null: false, default: ''
      t.integer :count, null: false, default: 0
    end
    add_index :csp_violations, %i[day directive blocked document_path source], unique: true, name: 'index_csp_violations_uniqueness'
  end
end
