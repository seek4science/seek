# Displaying workflow runs, and choosing the workflow version that was run.
module WorkflowRunsHelper
  RUN_CRATE_PROFILES = {
    'https://w3id.org/ro/wfrun/process/' => 'Process Run Crate',
    'https://w3id.org/ro/wfrun/workflow/' => 'Workflow Run Crate',
    'https://w3id.org/ro/wfrun/provenance/' => 'Provenance Run Crate'
  }.freeze

  def workflow_run_status_badge(status)
    return content_tag(:span, 'Unknown', class: 'none_text') if status.blank?

    label, style = WorkflowRun::ACTION_STATUSES[status] || [status, 'default']
    content_tag(:span, label, class: "label label-#{style}")
  end

  def workflow_run_duration(run)
    return content_tag(:span, 'Unknown', class: 'none_text') unless run.duration

    ActiveSupport::Duration.build(run.duration.round).inspect
  end

  # The Workflow Run Crate profiles a crate conforms to, by name and version.
  def workflow_run_crate_profiles(conforms_to)
    Array(conforms_to).filter_map do |id|
      prefix, name = RUN_CRATE_PROFILES.detect { |p, _| id.start_with?(p) }
      "#{name} #{id.delete_prefix(prefix).chomp('/')}" if prefix
    end
  end

  def workflow_run_version_options(workflow, selected)
    versions = workflow.visible_versions
    latest = workflow.latest_version&.version
    options = versions.reverse.map do |v|
      label = "Version #{v.version}"
      label += " - #{v.title}" if v.title.present? && v.title != workflow.title
      label += ' (latest)' if v.version == latest
      [label, v.version]
    end
    options_for_select(options, selected || latest)
  end

  def workflow_run_viewable_workflows
    Workflow.authorized_for('view', User.current_user).sort_by { |w| w.title.downcase }
  end

  # A link to the version of the workflow that was run, if it can be seen.
  def workflow_run_workflow_link(run)
    workflow = run.workflow
    return content_tag(:span, 'None', class: 'none_text') unless workflow
    return content_tag(:span, t('private_asset'), class: 'none_text') unless workflow.can_view?

    link_to("#{workflow.title} (version #{run.workflow_version})",
            workflow_path(workflow, version: run.workflow_version))
  end

  # The DataFile registered for an input or output file, linked if the user can see it, or whether it is still being
  # registered.
  def workflow_run_data_file(run, item)
    return if item[:url].blank?

    data_file = run.data_file_for_url(item[:url])
    if data_file
      return link_to(data_file.title, data_file) if data_file.can_view?

      content_tag(:span, t('private_asset'), class: 'none_text')
    elsif run.data_file_registration_task.in_progress?
      content_tag(:span, 'Being registered', class: 'none_text')
    else
      content_tag(:span, 'Not registered', class: 'none_text')
    end
  end

  # The size of an input or output file: the crate's contentSize, given as a number or a string of digits, otherwise the
  # size SEEK found for its DataFile.
  def workflow_run_content_size(run, item)
    size = item[:content_size]
    size = size.to_i if size.is_a?(String) && size.strip.match?(/\A\d+\z/)
    size = run.data_file_for_url(item[:url])&.content_blob&.file_size if !size.is_a?(Numeric) && item[:url].present?
    number_to_human_size(size) if size.is_a?(Numeric)
  end

  # The value of an input or output: a link to its file, its value, or its name.
  def workflow_run_parameter_value(item)
    if item[:url].present?
      link_to(item[:name].presence || item[:url], item[:url], target: '_blank', rel: 'noopener')
    elsif !item[:value].nil?
      content_tag(:code, item[:value].to_s)
    else
      item[:name].presence || item[:id]
    end
  end
end
