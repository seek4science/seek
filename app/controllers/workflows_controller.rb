require 'ro_crate'

class WorkflowsController < ApplicationController
  include Seek::IndexPager
  include Seek::AssetsCommon

  before_action :workflows_enabled?
  before_action :find_assets, only: [:index]
  before_action :find_and_authorize_requested_item, except: [:index, :new, :create, :preview, :update_annotations_ajax]
  before_action :find_display_asset, only: [:show, :download, :diagram, :ro_crate, :ro_crate_metadata, :edit_paths, :update_paths, :run]
  before_action :login_required, only: [:create, :create_version, :new_version,
                                        :create_from_files, :create_from_ro_crate,
                                        :create_metadata, :provide_metadata, :create_from_git, :create_version_from_git,
                                        :submit]
  before_action :find_or_initialize_workflow, only: [:create_from_files, :create_from_ro_crate]
  before_action :check_can_run, only: :run

  include Seek::Publishing::PublishingCommon
  include Seek::Doi::Minting
  include Seek::ISAGraphExtensions
  include RoCrateHandling
  include Legacy::WorkflowSupport

  api_actions :index, :show, :create, :update, :destroy, :ro_crate, :ro_crate_metadata, :create_version, :submit

  rescue_from ROCrate::Exception do |e|
    logger.error("Error whilst attempting to read RO-Crate for Workflow #{@workflow&.id}: #{e.exception.class.name} #{e.message}")
    message = if e.is_a?(ROCrate::ReadException)
                "Couldn't read RO-Crate metadata - check the RO-Crate is valid: #{e.message}"
              else
                "Couldn't read workflow files as an RO-Crate: #{e.message}"
              end
    respond_to do |format|
      format.html do
        flash[:error] = message
        redirect_to @workflow&.persisted? ? workflow_path(@workflow) : workflows_path
      end
      format.json { render json: { title: 'RO-Crate Read Error', detail: message }, status: :unprocessable_entity }
    end
  end

  def new_git_version
    @git_version = @workflow.latest_git_version.next_version(mutable: !@git_repository&.remote?)

    respond_to do |format|
      format.html
    end
  end

  def new_version
    if @workflow.is_git_versioned?
      redirect_to new_git_version_workflow_path(@workflow)
    else
      respond_to do |format|
        format.html
      end
    end
  end

  def create_version
    if params[:ro_crate]
      handle_ro_crate_api_post(true)
    else
      if handle_upload_data(true)
        comments = params[:revision_comments]
        respond_to do |format|
          if @workflow.save_as_new_version(comments)

            flash[:notice]="New version uploaded - now on version #{@workflow.version}"
          else
            flash[:error]="Unable to save new version"
          end
          format.html {redirect_to @workflow }
        end
      else
        flash[:error] = flash.now[:error]
        redirect_to @workflow
      end
    end
  end

  # PUT /Workflows/1
  def update
    update_annotations(params[:tag_list], @workflow) if params.key?(:tag_list)
    update_sharing_policies @workflow
    update_relationships(@workflow,params)

    respond_to do |format|
      if @workflow.update(workflow_params)
        flash[:notice] = "#{t('workflow')} metadata was successfully updated."
        format.html { redirect_to workflow_path(@workflow) }
        format.json { render json: @workflow, include: [params[:include]] }
      else
        format.html { render action: 'edit' }
        format.json { render json: json_api_errors(@workflow), status: :unprocessable_entity }
      end
    end
  end

  # Takes a single RO-Crate zip file
  def create_from_ro_crate
    @crate_extractor = WorkflowCrateExtractor.new(ro_crate_extractor_params.merge(
      params: params.key?(:workflow) ? workflow_params : {}))
    @workflow = @crate_extractor.build

    respond_to do |format|
      if @crate_extractor.valid?
        format.html { render :provide_metadata }
      else
        format.html { render action: :new, status: :unprocessable_entity }
      end
    end
  end

  # Creates an RO-Crate zip file from several files
  def create_from_files
    @crate_builder = WorkflowRepositoryBuilder.new(ro_crate_params)
    @crate_builder.workflow_class = @workflow.workflow_class
    @workflow = @crate_builder.build

    respond_to do |format|
      if @crate_builder.valid?
        format.html { render :provide_metadata }
      else
        format.html { render action: :new, status: :unprocessable_entity }
      end
    end
  end

  # Takes a remote Git repository and target ref
  def create_from_git
    wizard = GitWorkflowWizard.new(params: workflow_params)
    @workflow = wizard.run
    @display_workflow = @workflow.git_version

    respond_to do |format|
      format.html { wizard.next_step.nil? ? redirect_to(@workflow) : render(wizard.next_step) }
    end
  end

  def create_version_from_git
    wizard = GitWorkflowWizard.new(params: workflow_params, workflow: @workflow)
    @workflow = wizard.run
    @display_workflow = @workflow.git_version

    respond_to do |format|
      format.html { wizard.next_step.nil? ? redirect_to(@workflow) : render(wizard.next_step) }
    end
  end

  def create_version_from_ro_crate
    @crate_extractor = WorkflowCrateExtractor.new(ro_crate_extractor_params.merge(workflow: @workflow))
    @workflow = @crate_extractor.build(update_creators: false)

    respond_to do |format|
      if @crate_extractor.valid?
        format.html { render :provide_metadata }
      else
        @git_version = @workflow.git_version
        format.html { render action: :new_git_version, status: :unprocessable_entity }
      end
    end
  end

  #
  # # Displays the form Wizard for providing the metadata for the workflow
  # def provide_metadata
  #   extract_metadata
  #   metadata = @metadata
  #   @warnings ||= metadata.delete(:warnings) || []
  #   @errors ||= metadata.delete(:errors) || []
  #   @workflow.assign_attributes(metadata)
  #
  #   respond_to do |format|
  #     format.html
  #   end
  # end

  # Receives the submitted metadata and registers the workflow
  def create_metadata
    @workflow = Workflow.new(workflow_params)
    update_sharing_policies(@workflow)
    filter_associated_projects(@workflow)

    @content_blob = ContentBlob.where(uuid: params[:content_blob_uuid], asset_id: nil).first
    @workflow.errors.add(:content_blob, 'was not found') unless @content_blob
    @workflow.content_blob = @content_blob
    update_annotations(params[:tag_list], @workflow) if params.key?(:tag_list)
    if params[:content_blob_uuid].present?
      valid = @content_blob && @workflow.save && @content_blob.save
      @content_blob.update_column(:asset_id, nil) unless valid
    elsif @workflow.git_version_attributes.present?
      valid = @workflow.save
    else
      valid = false
    end

    if valid
      update_relationships(@workflow, params)

      respond_to do |format|
        flash[:notice] = "#{t('workflow')} was successfully uploaded and saved." if flash.now[:notice].nil?

        format.html { redirect_to workflow_path(@workflow) }
        format.json { render json: @workflow }
      end
    else
      respond_to do |format|
        format.html do
          render :provide_metadata, status: :unprocessable_entity
        end
      end
    end
  end

  def create_version_metadata
    @workflow = Workflow.find(params[:id])
    @workflow.assign_attributes(workflow_params)
    update_sharing_policies(@workflow)
    filter_associated_projects(@workflow)
    update_annotations(params[:tag_list], @workflow) if params.key?(:tag_list)

    if params[:content_blob_uuid].present?
      #associate the content blob with the workflow
      @content_blob = ContentBlob.where(uuid: params[:content_blob_uuid], asset_id: nil).first
      @workflow.errors.add(:content_blob, 'was not found') unless @content_blob
      new_version = @workflow.version += 1
      old_content_blob = @workflow.content_blob
      @content_blob.asset_version = new_version
      @workflow.content_blob = @content_blob
      # asset_id and asset_type on the previous content blob get blanked out after the above command is run,
      # so need to restore them:
      old_content_blob&.update_columns(asset_id: @workflow.id, asset_type: @workflow.class.polymorphic_name)
      valid = @content_blob && @workflow.save_as_new_version(params[:revision_comments]) && @content_blob.save
      @content_blob.update_column(:asset_id, nil) unless valid # Have to do this otherwise the content blob keeps the workflow's ID
    elsif @workflow.git_version_attributes.present?
      valid = @workflow.save_as_new_git_version.valid?
    else
      valid = false
    end

    if valid
      object = object_for_request
      ActivityLog.create(action: 'update',
                         culprit: current_user,
                         referenced: object.projects.first,
                         controller_name: controller_name,
                         activity_loggable: object,
                         data: object.title,
                         user_agent: request.env['HTTP_USER_AGENT'])

      update_relationships(@workflow, params)

      respond_to do |format|
        flash[:notice] = "#{t('workflow')} was successfully uploaded and saved." if flash.now[:notice].nil?

        format.html { redirect_to workflow_path(@workflow) }
        format.json { render json: @workflow }
      end
    else
      respond_to do |format|
        format.html do
          render :provide_metadata, status: :unprocessable_entity
        end
      end
    end
  end

  def diagram
    @diagram = @display_workflow.diagram
    if @diagram
      response.set_header('Content-Security-Policy', USER_SVG_CSP)
      send_file(@diagram.path,
                filename: @diagram.filename,
                type: @diagram.content_type,
                disposition: 'inline')
    else
      head :not_found
    end
  end

  def download
    ro_crate
  end

  def ro_crate
    send_ro_crate(@display_workflow.ro_crate_zip,
                  "workflow-#{@workflow.id}-#{@display_workflow.version}.crate.zip")
  end

  def ro_crate_metadata
    metadata = @display_workflow.ro_crate.metadata
    json = metadata.generate
    response.headers['Content-Length'] = json.length.to_s
    send_data(json, filename: metadata.id, type: 'application/json', disposition: 'inline')
  end

  def edit_paths

  end

  def update_paths
    respond_to do |format|
      if @workflow.update(workflow_params) && @display_workflow.reload.update(git_version_path_params)
        if params[:extract_metadata] == '1'
          extractor = @workflow.extractor
          @workflow.provide_metadata(extractor.metadata)
          flash[:notice] = "#{t('workflow')} files annotated and metadata was re-extracted. Please review the changes and confirm (or cancel to keep the existing metadata)."
          format.html { render :edit }
        else
          flash[:notice] = "#{t('workflow')} files were annotated successfully."
          format.html { redirect_to workflow_path(@workflow) }
          format.json { render json: @workflow, include: [params[:include]] }
        end
      else
        format.html { render action: 'edit_paths', status: :unprocessable_entity }
        format.json { render json: json_api_errors(@workflow), status: :unprocessable_entity }
      end
    end
  end

  def create
    if params[:ro_crate]
      handle_ro_crate_api_post
    else
      super
    end
  end

  def filter
    scope = Workflow
    scope = scope.joins(:projects).where(projects: { id: current_user.person.projects }) unless (params[:all_projects] == 'true')
    @workflows = scope.where('workflows.title LIKE ?', "%#{params[:filter]}%").distinct.authorized_for('view').first(20)

    respond_to do |format|
      format.html { render partial: 'workflows/association_preview', collection: @workflows }
    end
  end

  def submit
    @crate_extractor = WorkflowCrateExtractor.new(ro_crate: { data: params[:ro_crate] }, params: workflow_params, detect_workflow: true)

    if @crate_extractor.valid?
      @workflow = @crate_extractor.build(update_creators: true)
      new_version = !@workflow.id.nil?

      if @workflow.save && (!new_version || @workflow.git_version.save)
        object = object_for_request
        if @crate_extractor.git_version.present?
          ActivityLog.create(action: new_version ? 'update' : 'create',
                             culprit: current_user,
                             referenced: object.projects.first,
                             controller_name: controller_name,
                             activity_loggable: object,
                             data: object.title,
                             user_agent: request.env['HTTP_USER_AGENT'])
        end
        render json: @workflow, include: json_api_include_param
      else
        render json: json_api_errors(@workflow), status: :unprocessable_entity
      end
    else
      render json: json_api_errors(@crate_extractor), status: :unprocessable_entity
    end
  end

  def run
    instance_url = run_params[:execution_instance_url]
    # Support other execution methods in the future
    respond_to do |format|
      format.html { redirect_to @display_workflow.run_url(instance_url), allow_other_host: true }
    end
  end

  private

  def handle_ro_crate_api_post(new_version = false)
    return legacy_handle_ro_crate_api_post(new_version) unless Seek::Config.git_support_enabled

    @crate_extractor = WorkflowCrateExtractor.new(ro_crate: { data: params[:ro_crate] }, params: workflow_params)
    if new_version
      if @workflow.latest_git_version.remote?
        @workflow.errors.add(:base, 'Cannot add RO-Crate to remote workflows.')
        render json: json_api_errors(@workflow), status: :unprocessable_entity
        return
      else
        @crate_extractor.workflow = @workflow
      end
    end
    @workflow = @crate_extractor.build

    if @crate_extractor.valid?
      if (!new_version || @workflow.git_version.save) && @workflow.save
        render json: @workflow, include: json_api_include_param
      else
        render json: json_api_errors(@workflow), status: :unprocessable_entity
      end
    else
      render json: json_api_errors(@crate_extractor), status: :unprocessable_entity
    end
  end

  def find_or_initialize_workflow
    if params[:workflow_id]
      @workflow = Workflow.find(params[:workflow_id])
    else
      @workflow = Workflow.new(workflow_class_id: params[:workflow_class_id])
    end
  end

  def workflow_params
    params.require(:workflow).permit(:title, :description, :workflow_class_id, # :metadata,
                                     { project_ids: [] }, :license,
                                     { special_auth_codes_attributes: [:code, :expiration_date, :id, :_destroy] },
                                     { creator_ids: [] }, { assay_assets_attributes: [:assay_id] },
                                     { publication_ids: [] }, { presentation_ids: [] }, { document_ids: [] }, { data_file_ids: [] }, { sop_ids: [] },
                                     { workflow_data_files_attributes:[:id, :data_file_id, :workflow_data_file_relationship_id, :_destroy] },
                                     :internals, :maturity_level, :source_link_url, :execution_instance_url,
                                     { topic_annotations: [] }, { operation_annotations: [] }, { discipline_annotations: [] },
                                     { discussion_links_attributes: [:id, :url, :label, :_destroy] },
                                     { git_version_attributes: [:name, :comment, :ref, :commit, :root_path,
                                                                :git_repository_id, :main_workflow_path,
                                                                :abstract_cwl_path, :diagram_path, :remote,
                                                                { remote_sources: {} }] }, :is_git_versioned,
                                     { tools_attributes: [:bio_tools_id, :name] },
                                      *creator_related_params)
  end

  alias_method :asset_params, :workflow_params

  def ro_crate_params
    params.require(:ro_crate).permit({ main_workflow: [:data, :data_url, :make_local_copy] },
                                     { abstract_cwl: [:data, :data_url, :make_local_copy] },
                                     { diagram: [:data, :data_url, :make_local_copy] }).merge(
      params.fetch(:workflow, {}).permit(project_ids: []))
  end

  def ro_crate_extractor_params
    params.permit(ro_crate: [:data, :data_url, :make_local_copy])
  end

  def git_version_path_params
    params.require(:git_version).permit(:main_workflow_path, :abstract_cwl_path, :diagram_path)
  end

  def run_params
    params.permit(:execution_instance_url)
  end

  def valid_execution_instance_url?(url)
    uri = URI.parse(url)
    uri.absolute? && %w[http https].include?(uri.scheme)
  rescue URI::InvalidURIError
    false
  end

  def check_can_run
    execution_instance_url = run_params.fetch(:execution_instance_url, nil)
    if !execution_instance_url.nil? && !valid_execution_instance_url?(execution_instance_url)
      message = 'Invalid execution instance URL'
      respond_to do |format|
        format.html do
          flash[:error] = message
          redirect_to workflow_path(@workflow)
        end
        format.json { render json: { title: 'Invalid URL', detail: message }, status: :unprocessable_entity }
      end
    else
      return if @workflow.can_run?(execution_instance_url)

      error('Execution is not supported for this workflow', '')
    end
  end
end
