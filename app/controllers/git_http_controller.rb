# Read-only git "Smart HTTP" access to the git repositories of git-versioned resources, so they can be cloned and
# fetched with the git CLI, e.g.:
#
#   git clone https://seek.example.com/workflows/123.git
#
# Private resources can be accessed using HTTP Basic credentials, where the password is either the user's SEEK password
# or one of their API tokens (the username is ignored for API tokens).
#
# Pushing (git-receive-pack) and the "dumb" HTTP protocol are not supported.
#
# Routes are provided by the `:git` route concern, so any resource using it gets these endpoints.
class GitHTTPController < ApplicationController
  skip_forgery_protection
  skip_before_action :check_doorkeeper_scopes
  before_action :check_doorkeeper_read_scope, if: :doorkeeper_token

  before_action :skip_session
  before_action :git_support_enabled
  before_action :fetch_parent
  before_action :authorize_parent, except: %i[show receive_pack]
  before_action :fetch_repository, only: %i[info_refs upload_pack]
  before_action :redirect_remote_repository, only: [:info_refs]

  # Visiting the clone URL in a browser goes to the resource's page.
  def show
    redirect_to polymorphic_path(@parent_resource)
  end

  def info_refs
    case params[:service]
    when Git::UploadPack::SERVICE
      no_cache
      render body: git_upload_pack.advertise_refs, content_type: 'application/x-git-upload-pack-advertisement'
      response.charset = false
    when 'git-receive-pack'
      receive_pack
    else
      render plain: "Only the git Smart HTTP protocol is supported. Please upgrade your git client.\n",
             status: :forbidden
    end
  end

  def upload_pack
    unless request.content_mime_type.to_s == 'application/x-git-upload-pack-request'
      head :unsupported_media_type
      return
    end

    no_cache
    response.content_type = 'application/x-git-upload-pack-result'
    response.charset = false
    self.response_body = git_upload_pack.response_body(request_body)
  end

  def receive_pack
    render plain: "Pushing to #{Seek::Config.instance_name} is not supported.\n", status: :forbidden
  end

  private

  # Git clients don't use cookies, so don't create a session for each request.
  def skip_session
    request.session_options[:skip] = true
  end

  def git_support_enabled
    raise ActiveRecord::RecordNotFound unless Seek::Config.git_support_enabled
  end

  def check_doorkeeper_read_scope
    doorkeeper_authorize!(:read, :write)
  end

  def fetch_parent
    get_parent_resource
    raise ActiveRecord::RecordNotFound unless @parent_resource.try(:is_git_versioned?)
  end

  def authorize_parent
    return if @parent_resource.can_download?

    if current_user.nil?
      # Prompts the git client for credentials.
      request_http_basic_authentication(Seek::Config.instance_name)
    elsif @parent_resource.can_view?
      render plain: "You are not permitted to download this #{@parent_resource.class.model_name.human}.\n",
             status: :forbidden
    else
      raise ActiveRecord::RecordNotFound
    end
  end

  # All versions of a resource normally share a single repository, so use the latest version's.
  def fetch_repository
    @git_version = @parent_resource.latest_git_version
    @git_repository = @git_version&.git_repository
    raise ActiveRecord::RecordNotFound unless @git_repository && File.directory?(@git_repository.local_path)
  end

  # SEEK only holds a mirror of remote repositories, so send the client to the original.
  # Git follows redirects on the initial `info/refs` request and uses the new location for the rest of the session.
  def redirect_remote_repository
    return unless @git_repository.remote?

    uri = URI.parse(@git_repository.remote)
    raise ActiveRecord::RecordNotFound unless %w[http https].include?(uri.scheme)

    base = @git_repository.remote.chomp('/')
    redirect_to "#{base}/info/refs?service=#{CGI.escape(params[:service].to_s)}", allow_other_host: true
  rescue URI::InvalidURIError
    raise ActiveRecord::RecordNotFound
  end

  def git_upload_pack
    @git_upload_pack ||= Git::UploadPack.new(@git_repository, visible_refs: visible_refs)
  end

  # The refs of every version the current user is allowed to see, plus the default branch, which HEAD points to and
  # which always tracks the latest version.
  def visible_refs
    refs = @parent_resource.git_versions.select do |version|
      version.git_repository_id == @git_repository.id && version.visible?(current_user)
    end.map(&:ref)

    refs + [Git::Operations::DEFAULT_LOCAL_REF]
  end

  # Git compresses large request bodies.
  def request_body
    body = request.raw_post
    body = ActiveSupport::Gzip.decompress(body) if request.headers['Content-Encoding'] == 'gzip'
    body
  end

  def no_cache
    expires_now
    response.headers['Expires'] = 'Fri, 01 Jan 1980 00:00:00 GMT'
    response.headers['Pragma'] = 'no-cache'
  end

  # Git clients can't do anything useful with the standard HTML error pages.
  def render_not_found_error(_exception = nil)
    render plain: "Repository not found.\n", status: :not_found
  end

  # Use API tokens as Basic auth passwords, since git can't send bearer tokens without extra configuration.
  def user_from_basic_auth
    authenticate_with_http_basic do |username, password|
      next if password.blank?

      user = User.from_api_token(password) || User.authenticate(username, password)
      sleep 2 if Rails.env.production? && !user # Throttle incorrect login
      user
    end
  end
end
