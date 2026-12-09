require 'test_helper'
require 'open3'
require 'puma'

class GitHTTPTest < ActionDispatch::IntegrationTest
  MASTER_SHA = '96aee188b2f9c145860f21dc182608fec5084a8a'.freeze
  ADVERTISEMENT = 'application/x-git-upload-pack-advertisement'.freeze
  RESULT = 'application/x-git-upload-pack-result'.freeze

  setup do
    @workflow = FactoryBot.create(:local_git_workflow, policy: FactoryBot.create(:downloadable_public_policy))
    @manager = @workflow.contributor.user
  end

  test 'advertises refs for a public workflow' do
    get info_refs_path(@workflow)

    assert_response :success
    assert_equal ADVERTISEMENT, response.media_type
    assert_equal ADVERTISEMENT, response.headers['Content-Type']
    assert_includes response.headers['Cache-Control'], 'no-cache'
    assert response.body.start_with?("001e# service=git-upload-pack\n0000")
    assert_equal({ 'HEAD' => MASTER_SHA, 'refs/heads/master' => MASTER_SHA }, advertised_refs)
    assert_nil response.cookies['_seek_session'] # No session created
  end

  test 'serves a pack for an advertised ref' do
    post "/workflows/#{@workflow.id}.git/git-upload-pack",
         params: upload_pack_request(MASTER_SHA),
         headers: { 'Content-Type' => 'application/x-git-upload-pack-request' }

    assert_response :success
    assert_equal RESULT, response.headers['Content-Type']
    assert_includes response.body.b, 'PACK'
  end

  test 'accepts gzipped requests' do
    post "/workflows/#{@workflow.id}.git/git-upload-pack",
         params: ActiveSupport::Gzip.compress(upload_pack_request(MASTER_SHA)),
         headers: { 'Content-Type' => 'application/x-git-upload-pack-request', 'Content-Encoding' => 'gzip' }

    assert_response :success
    assert_includes response.body.b, 'PACK'
  end

  test 'does not serve objects only reachable from hidden refs' do
    repo = @workflow.git_version.git_repository.git_base
    secret = Rugged::Commit.create(repo.base, tree: repo.head.target.tree, parents: [], message: 'secret',
                                              author: git_author, committer: git_author)
    repo.references.create('refs/heads/secret', secret)

    get info_refs_path(@workflow)
    refute_includes advertised_refs.keys, 'refs/heads/secret'
    refute_includes advertised_refs.values, secret

    post "/workflows/#{@workflow.id}.git/git-upload-pack",
         params: upload_pack_request(secret),
         headers: { 'Content-Type' => 'application/x-git-upload-pack-request' }
    refute_includes response.body.b, 'PACK'
  end

  test 'only advertises refs of versions the user can see' do
    v1 = @workflow.git_version
    disable_authorization_checks do
      assert v1.lock
      @workflow.save_as_new_git_version(name: 'version 2', ref: 'refs/heads/master', mutable: true)
      v1.update!(visibility: :private)
    end
    tag = v1.reload.ref
    assert tag.start_with?('refs/tags/')

    get info_refs_path(@workflow)
    assert_response :success
    refute_includes advertised_refs.keys, tag
    assert_includes advertised_refs.keys, 'refs/heads/master'

    get info_refs_path(@workflow), headers: basic_auth(@manager.login, @manager.api_tokens.create!(title: 'git').token)
    assert_response :success
    assert_includes advertised_refs.keys, tag
  end

  test 'requests credentials for a private workflow' do
    @workflow.policy.update!(access_type: Policy::NO_ACCESS)

    get info_refs_path(@workflow)
    assert_response :unauthorized
    assert response.headers['WWW-Authenticate'].start_with?('Basic')

    post "/workflows/#{@workflow.id}.git/git-upload-pack",
         params: upload_pack_request(MASTER_SHA),
         headers: { 'Content-Type' => 'application/x-git-upload-pack-request' }
    assert_response :unauthorized
  end

  test 'accepts an API token as a basic auth password' do
    @workflow.policy.update!(access_type: Policy::NO_ACCESS)
    token = @manager.api_tokens.create!(title: 'git').token

    get info_refs_path(@workflow), headers: basic_auth('anything', token)
    assert_response :success
    assert_equal MASTER_SHA, advertised_refs['refs/heads/master']

    get info_refs_path(@workflow), headers: basic_auth(@manager.login, 'wrong')
    assert_response :unauthorized
  end

  test 'accepts a password as a basic auth password' do
    @workflow.policy.update!(access_type: Policy::NO_ACCESS)

    get info_refs_path(@workflow), headers: basic_auth(@manager.login, generate_user_password)
    assert_response :success
  end

  test 'hides private workflows from users without access' do
    @workflow.policy.update!(access_type: Policy::NO_ACCESS)
    other = FactoryBot.create(:person).user

    get info_refs_path(@workflow), headers: basic_auth(other.login, other.api_tokens.create!(title: 'git').token)
    assert_response :not_found
  end

  test 'forbids download when only viewable' do
    @workflow.policy.update!(access_type: Policy::VISIBLE)

    get info_refs_path(@workflow)
    assert_response :unauthorized

    other = FactoryBot.create(:person).user
    get info_refs_path(@workflow), headers: basic_auth(other.login, other.api_tokens.create!(title: 'git').token)
    assert_response :forbidden
  end

  test 'rejects push' do
    get info_refs_path(@workflow, 'git-receive-pack')
    assert_response :forbidden

    post "/workflows/#{@workflow.id}.git/git-receive-pack"
    assert_response :forbidden
  end

  test 'rejects dumb http' do
    get "/workflows/#{@workflow.id}.git/info/refs"
    assert_response :forbidden
  end

  test 'redirects to remote repositories' do
    workflow = FactoryBot.create(:remote_git_workflow, policy: FactoryBot.create(:downloadable_public_policy))

    get info_refs_path(workflow)
    assert_redirected_to 'https://github.com/seek4science/workflow-test-fixture.git/info/refs?service=git-upload-pack'
  end

  test 'redirects browsers to the resource page' do
    get "/workflows/#{@workflow.id}.git"
    assert_redirected_to workflow_path(@workflow)
  end

  test '404s when git support is disabled' do
    with_config_value(:git_support_enabled, false) do
      get info_refs_path(@workflow)
      assert_response :not_found
    end
  end

  test '404s for non-git workflows' do
    workflow = FactoryBot.create(:workflow, policy: FactoryBot.create(:downloadable_public_policy))
    get info_refs_path(workflow)
    assert_response :not_found
  end

  test 'can be cloned and fetched with the git client' do
    @workflow.policy.update!(access_type: Policy::NO_ACCESS)
    token = @manager.api_tokens.create!(title: 'git').token

    with_server do |base|
      Dir.mktmpdir do |dir|
        url = "#{base.sub('://', "://git:#{token}@")}/workflows/#{@workflow.id}.git"
        out, status = Open3.capture2e(git_env, 'git', 'clone', url, 'clone', chdir: dir)
        assert status.success?, out

        clone = File.join(dir, 'clone')
        assert File.exist?(File.join(clone, 'concat_two_files.ga'))
        assert_equal MASTER_SHA, `git -C #{clone} rev-parse HEAD`.strip

        out, status = Open3.capture2e(git_env, 'git', 'fetch', chdir: clone)
        assert status.success?, out

        out, status = Open3.capture2e(git_env, 'git', 'push', 'origin', 'HEAD:refs/heads/new', chdir: clone)
        refute status.success?
        assert_includes out, 'not supported'
      end

      Dir.mktmpdir do |dir|
        out, status = Open3.capture2e(git_env, 'git', 'clone', "#{base}/workflows/#{@workflow.id}.git", chdir: dir)
        refute status.success?, out
      end
    end
  end

  private

  def info_refs_path(workflow, service = 'git-upload-pack')
    "/workflows/#{workflow.id}.git/info/refs?service=#{service}"
  end

  # Parse the pkt-line ref advertisement into { ref => sha }
  def advertised_refs
    body = response.body.b
    refs = {}
    pos = 0
    while pos < body.length
      len = body[pos, 4].to_i(16)
      if len.zero?
        pos += 4
        next
      end
      line = body[pos + 4, len - 4].chomp
      pos += len
      next if line.start_with?('#')

      sha, ref = line.split("\0").first.split(' ', 2)
      refs[ref] = sha
    end
    refs
  end

  def upload_pack_request(sha)
    pkt = ->(s) { format('%04x', s.bytesize + 4) + s }
    pkt.call("want #{sha} ofs-delta\n") + '0000' + pkt.call("done\n")
  end

  def basic_auth(username, password)
    { 'Authorization' => ActionController::HttpAuthentication::Basic.encode_credentials(username, password) }
  end

  def git_author
    { name: 'Test', email: 'test@example.com', time: Time.now }
  end

  def git_env
    { 'GIT_TERMINAL_PROMPT' => '0', 'GIT_CONFIG_NOSYSTEM' => '1', 'GIT_CONFIG_GLOBAL' => File::NULL,
      'GIT_ASKPASS' => 'true', 'SSH_ASKPASS' => nil }
  end

  # Runs the app in a real HTTP server, so the git client can talk to it.
  def with_server
    server = Puma::Server.new(Rails.application, nil, min_threads: 0, max_threads: 2,
                                                      log_writer: Puma::LogWriter.null)
    server.add_tcp_listener('127.0.0.1', 0)
    server.run
    yield "http://127.0.0.1:#{server.connected_ports.first}"
  ensure
    server&.stop(true)
  end
end
