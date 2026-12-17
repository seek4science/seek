require 'test_helper'
require 'oidc_test_helper'
require 'minitest/mock'

class AuthenticationTest < ActionDispatch::IntegrationTest
  include OIDCTestHelper

  def setup
    @user = FactoryBot.create(:user,
                    login: 'my-user',
                    password: 'my-password',
                    password_confirmation: 'my-password')
    api_token = @user.api_tokens.create!(title: 'my token')
    @token = api_token.token
    @user.person.update_column(:email, 'my-user@example.com')

    @document = FactoryBot.create(:private_document, contributor: @user.person)

    WebMock.reset!
    clear_rails_cache
    stub_oidc_provider
  end

  def teardown
    clear_rails_cache
  end

  test 'authenticate using HTTP basic' do
    get document_path(@document), headers: { 'Authorization' => basic_auth('my-user', 'my-password') }

    assert_response :success
    assert_equal @user.id, session[:user_id]
  end

  test 'authenticate using HTTP basic with email instead of login' do
    get document_path(@document), headers: { 'Authorization' => basic_auth('my-user@example.com', 'my-password') }

    assert_response :success
    assert_equal @user.id, session[:user_id]
  end

  test 'authenticate using API token' do
    get document_path(@document), headers: { 'Authorization' => token_auth(@token) }

    assert_response :success
    assert_nil session[:user_id]
    assert_no_session_cookie
  end

  test 'authenticate using API token with the Bearer scheme' do
    get document_path(@document), headers: { 'Authorization' => bearer_auth(@token) }

    assert_response :success
    assert_nil session[:user_id]
    assert_no_session_cookie
  end

  test 'a request with an API token is not authenticated by its session' do
    post '/session', params: { login: 'my-user', password: 'my-password' }
    assert_equal @user.id, session[:user_id]

    get document_path(@document), headers: { 'Authorization' => token_auth('not-a-valid-token') }

    assert_response :forbidden
  end

  test 'authenticate using session' do
    post '/session', params: { login: 'my-user', password: 'my-password' }
    assert_equal @user.id, session[:user_id]

    get document_path(@document)
    assert_response :success
  end

  test 'authenticate using cookie (auth token)' do
    @user.remember_me
    cookies[:auth_token] = @user.remember_token

    get document_path(@document)

    assert_response :success
    assert_equal @user.id, session[:user_id]
  end

  test 'do not authenticate using expired cookie (auth token)' do
    @user.remember_me
    cookies[:auth_token] = @user.remember_token
    @user.update_column(:remember_token_expires_at, 3.months.ago)

    get document_path(@document)

    assert_response :forbidden
    assert_nil session[:user_id]
  end

  test 'authenticate using doorkeeper with token in query params' do
    oauth_access_token = FactoryBot.create(:oauth_access_token, resource_owner_id: @user.id)

    get document_path(@document), params: { access_token: oauth_access_token.token }

    assert_response :success
    assert_equal @user.id, session[:user_id]
  end

  test 'do not authenticate using doorkeeper with expired token' do
    oauth_access_token = FactoryBot.create(:oauth_access_token, resource_owner_id: @user.id, created_at: 3.years.ago)

    get document_path(@document), headers: { 'Authorization' => bearer_auth(oauth_access_token.token) }

    assert_response :unauthorized
    assert_nil session[:user_id]
  end


  test 'authenticate using OIDC access token' do
    @user.identities.create!(provider: 'oidc', uid: 'oidc-subject-1')

    with_oidc_api_enabled do
      get document_path(@document), headers: { 'Authorization' => bearer_auth(signed_oidc_token) }
    end

    assert_response :success
    assert_nil session[:user_id]
    assert_no_session_cookie
  end

  test 'an OIDC access token does not leave a session that outlives it' do
    @user.identities.create!(provider: 'oidc', uid: 'oidc-subject-1')

    with_oidc_api_enabled do
      get document_path(@document), headers: { 'Authorization' => bearer_auth(signed_oidc_token) }
      assert_response :success

      get document_path(@document)
      assert_response :forbidden

      expired = signed_oidc_token({ exp: 10.minutes.ago.to_i })
      get document_path(@document), headers: { 'Authorization' => bearer_auth(expired) }
      assert_response :forbidden
    end
  end

  test 'a request with an expired OIDC access token is not authenticated by its session' do
    @user.identities.create!(provider: 'oidc', uid: 'oidc-subject-1')
    post '/session', params: { login: 'my-user', password: 'my-password' }
    assert_equal @user.id, session[:user_id]

    with_oidc_api_enabled do
      expired = signed_oidc_token({ exp: 10.minutes.ago.to_i })
      get document_path(@document), headers: { 'Authorization' => bearer_auth(expired) }
    end

    assert_response :forbidden
  end

  test 'do not authenticate using OIDC access token when it is not enabled for the API' do
    @user.identities.create!(provider: 'oidc', uid: 'oidc-subject-1')

    with_oidc_api_enabled do
      with_config_value(:omniauth_oidc_api_enabled, false) do
        get document_path(@document), headers: { 'Authorization' => bearer_auth(signed_oidc_token) }
      end
    end

    assert_response :forbidden
    assert_nil session[:user_id]
    assert_not_requested :get, "#{OIDC_ISSUER}/.well-known/openid-configuration"
  end

  test 'do not authenticate using OIDC access token for a subject with no identity' do
    with_oidc_api_enabled do
      get document_path(@document), headers: { 'Authorization' => bearer_auth(signed_oidc_token) }
    end

    assert_response :forbidden
    assert_nil session[:user_id]
  end

  test 'do not authenticate using an expired OIDC access token' do
    @user.identities.create!(provider: 'oidc', uid: 'oidc-subject-1')

    with_oidc_api_enabled do
      token = signed_oidc_token({ exp: 10.minutes.ago.to_i })
      get document_path(@document), headers: { 'Authorization' => bearer_auth(token) }
    end

    assert_response :forbidden
    assert_nil session[:user_id]
  end

  test 'does not look an OIDC access token up as an API token once it has been refused' do
    looked_up = false

    with_oidc_api_enabled do
      token = signed_oidc_token({ exp: 10.minutes.ago.to_i })
      User.stub(:from_api_token, ->(_) { looked_up = true; nil }) do
        get document_path(@document), headers: { 'Authorization' => bearer_auth(token) }
      end
    end

    assert_response :forbidden
    assert_nil session[:user_id]
    assert_not looked_up, 'a JWT cannot be an API token, so it should not be looked up as one'
  end

  test 'authenticate using API token while OIDC access tokens are accepted' do
    with_oidc_api_enabled do
      get document_path(@document), headers: { 'Authorization' => token_auth(@token) }
    end

    assert_response :success
    assert_nil session[:user_id]
    assert_not_requested :get, "#{OIDC_ISSUER}/.well-known/openid-configuration"
  end

  private

  def assert_no_session_cookie
    assert_nil response.cookies['_seek_session'], 'a request authenticated by a token should not be given a session'
  end

  def token_auth(token)
    "Token #{token}"
  end

  def bearer_auth(token)
    "Bearer #{token}"
  end

  def basic_auth(username, password)
    ActionController::HttpAuthentication::Basic.encode_credentials(username, password)
  end
end
