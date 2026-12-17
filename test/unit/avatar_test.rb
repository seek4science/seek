require 'test_helper'

class AvatarTest < ActiveSupport::TestCase
  test 'requires owner' do
    avatar = Avatar.new(image_file: File.open("#{Rails.root}/test/fixtures/files/file_picture.png", 'rb'))
    refute avatar.valid?
    avatar.owner = FactoryBot.create :project
    assert avatar.valid?
  end

  test 'special flag to skip owner validation' do
    avatar = Avatar.new(image_file: File.open("#{Rails.root}/test/fixtures/files/file_picture.png", 'rb'))
    refute avatar.skip_owner_validation
    refute avatar.valid?

    avatar = Avatar.new(image_file: File.open("#{Rails.root}/test/fixtures/files/file_picture.png", 'rb'), skip_owner_validation: true)
    assert avatar.skip_owner_validation
    assert avatar.valid?
  end

  test 'public_asset_url' do
    avatar = FactoryBot.create(:avatar)
    assert_equal "/assets/avatar-images/#{avatar.id}-10x10.png", avatar.public_asset_url(10)

    corrupt = FactoryBot.create(:avatar)
    File.binwrite(corrupt.file_path, "%PDF-1.4\n%corrupt - not a valid image or PDF\n")
    corrupt = Avatar.find(corrupt.id) # fleximage keeps the uploaded image in memory
    refute corrupt.cache_exists?('10x10')
    assert_match(/image_unavailable.*\.svg/, corrupt.public_asset_url(10))
  end

  test 'resize_image raises error if the image file is missing' do
    avatar = FactoryBot.create(:avatar)
    File.delete(avatar.file_path)
    avatar = Avatar.find(avatar.id) # fleximage keeps the uploaded image in memory
    refute avatar.cache_exists?('10x10')
    assert_raises(Fleximage::Model::MasterImageNotFound) do
      avatar.resize_image('10x10')
    end
  end
end
