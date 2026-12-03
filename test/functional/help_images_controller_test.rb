require 'test_helper'

class HelpImagesControllerTest < ActionController::TestCase

  include AuthenticatedTestHelper

  def setup
    login_as(:quentin)
  end

  test 'should upload image' do
    with_config_value :internal_help_enabled, true do
      assert_difference('HelpImage.count', 1) do
        post :create, xhr: true, params: { help_document_id: help_documents(:one).identifier,
                                           content_blobs: [{ data: picture_file }] }
        assert_response :success
        assert_empty assigns(:error_text)
      end
    end
  end

  test 'should not upload text' do
    with_config_value :internal_help_enabled, true do
      assert_no_difference('HelpImage.count') do
        post :create, xhr: true, params: { help_document_id: help_documents(:one).identifier,
                                           content_blobs: [{ data: file_for_upload }] }
        assert_response :bad_request
        assert_not_empty assigns(:error_text)
        assert assigns(:error_text).any? { |e| e.include?('Not an image') }
      end
    end
  end

  test 'should delete image' do
    with_config_value :internal_help_enabled, true do
      image = help_documents(:one).images.create!(content_blob: FactoryBot.create(:image_content_blob))
      assert_difference('HelpImage.count', -1) do
        delete :destroy, xhr: true, params: { id: image.id }
        assert_response :success
      end
    end
  end

  test 'should view image' do
    with_config_value :internal_help_enabled, true do
      image = help_documents(:one).images.create!(content_blob: FactoryBot.create(:image_content_blob))
      get :view, params: { id: image.id }
      assert_response :success
    end
  end

  test 'should view image unavailable placeholder if image cannot be resized' do
    with_config_value :internal_help_enabled, true do
      blob = FactoryBot.create(:content_blob, original_filename: 'corrupt.png', content_type: 'image/png',
                                              data: "%PDF-1.4\n%corrupt - not a valid image or PDF\n")
      image = help_documents(:one).images.create!(content_blob: blob)
      get :view, params: { id: image.id, image_size: '64x64' }
      assert_response :success
      assert_equal 'image/svg+xml', @response.media_type
      assert_equal File.binread(Seek::ActsAsFleximageExtension::IMAGE_UNAVAILABLE_PATH), @response.body
    end
  end

  test 'should view image without a content type' do
    with_config_value :internal_help_enabled, true do
      blob = FactoryBot.create(:image_content_blob)
      image = help_documents(:one).images.create!(content_blob: blob)
      blob.update_column(:content_type, nil) # content type is otherwise detected on save
      get :view, params: { id: image.id }
      assert_response :success
      assert_equal 'application/octet-stream', @response.media_type
    end
  end

  private

  def picture_file
    fixture_file_upload('file_picture.png', 'image/png')
  end
end
