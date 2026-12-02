class ModelImagesController < ApplicationController
  before_action :find_model_image_auth

  def show
    path = @model_image.file_path
    type = 'image/png'
    if params[:size]
      size = if params[:size] == 'large'
               ModelImage::LARGE_SIZE
             else
               params[:size]
             end
      if @model_image.resize_image(size)
        path = @model_image.full_cache_path(size)
      else
        path = Seek::ActsAsFleximageExtension::IMAGE_UNAVAILABLE_PATH
        type = 'image/svg+xml'
      end
    end

    respond_to do |format|
      format.html do
        send_file(path, type: type, disposition: 'inline')
        headers['Content-Length'] = File.size(path).to_s
      end
    end
  end

  private

  def find_model_image_auth
    @model = Model.find(params[:model_id])
    if is_auth?(@model, :view)
      @model_image = @model.model_images.where(id: params[:id]).first
      if @model_image.nil?
        flash[:error] = 'Image not found or belongs to a different model.'
        redirect_to root_path
      end
    else
      flash[:error] = "You can only view images for #{I18n.t('model').pluralize} you can access"
      redirect_to root_path
    end
  end
end
