# Registers runs of workflows, from uploaded Workflow Run RO-Crates.
class WorkflowRunsController < ApplicationController
  include Seek::IndexPager
  include Seek::AssetsCommon

  before_action :workflows_enabled?
  before_action :workflow_runs_enabled?
  before_action :find_assets, only: [:index]
  before_action :find_and_authorize_requested_item,
                except: %i[index new create preview update_annotations_ajax]
  before_action :set_display_asset, only: %i[show download]

  include Seek::Publishing::PublishingCommon

  def show
    respond_to do |format|
      format.html
      format.rdf { render template: 'rdf/show' }
    end
  end

  def create
    item = initialize_asset

    if workflow_viewable?(item) && handle_upload_data
      create_asset_and_respond(item)
    else
      handle_upload_data_failure
    end
  end

  # Only the metadata can be changed. The crate, and the workflow that was run, are fixed when the run is registered.
  def update
    update_annotations(params[:tag_list], @workflow_run) if params.key?(:tag_list)
    update_sharing_policies @workflow_run
    update_relationships(@workflow_run, params)

    respond_to do |format|
      if @workflow_run.update(workflow_run_params)
        flash[:notice] = "#{t('workflow_run')} metadata was successfully updated."
        format.html { redirect_to workflow_run_path(@workflow_run) }
      else
        format.html { render action: 'edit' }
      end
    end
  end

  private

  def workflow_run_params
    permitted = [:title, :description, { project_ids: [] }, :license, *creator_related_params,
                 { special_auth_codes_attributes: %i[code expiration_date id _destroy] },
                 { discussion_links_attributes: %i[id url label _destroy] }]
    permitted += %i[workflow_id workflow_version use_crate_license] if %w[new create].include?(action_name)
    params.require(:workflow_run).permit(*permitted)
  end

  alias asset_params workflow_run_params

  # A run has no versions, so it is displayed, and downloaded, as itself.
  def set_display_asset
    @display_workflow_run = @workflow_run
  end

  def workflow_viewable?(item)
    return true if item.workflow.nil? || item.workflow.can_view?

    flash.now[:error] = "You are not authorized to view the #{t('workflow')} of this #{t('workflow_run')}."
    item.workflow = nil
    false
  end
end
