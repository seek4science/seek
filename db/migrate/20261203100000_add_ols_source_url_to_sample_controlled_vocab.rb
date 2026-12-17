class AddOlsSourceUrlToSampleControlledVocab < ActiveRecord::Migration[7.2]
  def change
    add_column :sample_controlled_vocabs, :ols_source_url, :string
  end
end
