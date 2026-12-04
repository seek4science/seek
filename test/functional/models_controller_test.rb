require 'test_helper'
require 'minitest/mock'

class ModelsControllerTest < ActionController::TestCase

  include AuthenticatedTestHelper
  include SharingFormTestHelper
  include GeneralAuthorizationTestCases

  def setup
    login_as(:model_owner)
  end

  test 'should return 406 when requesting RDF, as there is no schema.org description' do
    item = FactoryBot.create(:model, policy: FactoryBot.create(:public_policy))
    assert item.can_view?

    get :show, params: { id: item, format: :rdf }

    assert_response :not_acceptable
  end

  test 'should get index' do
    get :index
    assert_response :success
    assert_not_nil assigns(:models)
  end

  test 'should not download private' do
    model = FactoryBot.create :model_2_files, policy: FactoryBot.create(:private_policy)
    assert !model.can_download?(User.current_user)
    assert_no_difference('ActivityLog.count') do
      get :download, params: { id: model.id }
    end
    assert_redirected_to model_path(model)
    assert_not_nil flash[:error]
  end

  test 'should download without type information' do
    model = FactoryBot.create :typeless_model, policy: FactoryBot.create(:public_policy)
    assert model.can_download?
    assert_difference('ActivityLog.count') do
      get :download, params: { id: model.id }
    end
    assert_response :success
    assert_equal "attachment; filename=\"file_with_no_extension\"; filename*=UTF-8''file_with_no_extension", @response.header['Content-Disposition']
    assert_equal 'application/octet-stream', @response.header['Content-Type']
    assert_equal '31', @response.header['Content-Length']
  end

  test 'should download' do
    model = FactoryBot.create :model_2_files, title: 'this_model', policy: FactoryBot.create(:public_policy), contributor: User.current_user.person
    assert_difference('ActivityLog.count') do
      get :download, params: { id: model.id }
    end
    assert_response :success
    assert_equal "attachment; filename=\"this_model.zip\"; filename*=UTF-8''this_model.zip", @response.header['Content-Disposition']
    assert_equal 'application/zip', @response.header['Content-Type']
    assert_equal '3104', @response.header['Content-Length']
  end

  test 'should download model with a single file' do
    model = FactoryBot.create :model, title: 'this_model', policy: FactoryBot.create(:public_policy), contributor: User.current_user.person
    assert_difference('ActivityLog.count') do
      get :download, params: { id: model.id }
    end
    assert_response :success
    assert_equal "attachment; filename=\"cronwright.xml\"; filename*=UTF-8''cronwright.xml", @response.header['Content-Disposition']
    assert_equal 'application/xml', @response.header['Content-Type']
    assert_equal '5933', @response.header['Content-Length']
  end

  test 'should download multiple files with the same name' do
    # 2 files with different names
    model = FactoryBot.create :model_2_files, policy: FactoryBot.create(:public_policy), contributor: User.current_user.person
    get :download, params: { id: model.id }
    assert_response :success
    assert_equal 'application/zip', @response.header['Content-Type']
    assert_equal '3104', @response.header['Content-Length']
    zip_file_size1 = @response.header['Content-Length'].to_i

    # 3 files, 2 of them have the same name
    first_content_blob = model.content_blobs.first
    third_content_blob = FactoryBot.create(:cronwright_model_content_blob, asset: model, asset_version: model.version)
    assert_equal first_content_blob.original_filename, third_content_blob.original_filename
    model.content_blobs << third_content_blob

    get :download, params: { id: model.id }
    assert_response :success
    assert_equal 'application/zip', @response.header['Content-Type']
    assert_equal '4143', @response.header['Content-Length']
    zip_file_size2 = @response.header['Content-Length'].to_i

    # the same name file is not overwriten, by checking the zip file size
    assert_not_equal zip_file_size1, zip_file_size2
  end

  test 'should not download zip with only remote files' do
    stub_request(:head, 'http://www.abc.com').to_return(headers: { content_length: 500, content_type: 'text/plain' }, status: 200)

    model = FactoryBot.create :model_2_remote_files, title: 'this_model', policy: FactoryBot.create(:public_policy), contributor: User.current_user.person
    assert_difference('ActivityLog.count') do
      get :download, params: { id: model.id }
    end
    assert_response :redirect
    assert flash[:error].include?('remote')
  end

  test 'should not create model with file url' do
    file_path = File.expand_path(__FILE__) # use the current file
    file_url = 'file://' + file_path
    uri = URI.parse(file_url)

    assert_no_difference('Model.count') do
      assert_no_difference('ContentBlob.count') do
        post :create, params: { model: { title: 'Test' }, content_blobs: [{ data_url: uri.to_s }], policy_attributes: valid_sharing }
      end
    end
    assert_not_nil flash[:error]
  end

  test 'creators show in list item' do
    p1 = FactoryBot.create :person
    p2 = FactoryBot.create :person
    model = FactoryBot.create(:model, title: 'ZZZZZ', creators: [p2], contributor: p1, policy: FactoryBot.create(:public_policy, access_type: Policy::VISIBLE))

    get :index, params: { page: 'Z' }

    # check the test is behaving as expected:
    assert_equal p1, model.contributor
    assert model.creators.include?(p2)
    assert_select '.list_item_title a[href=?]', model_path(model), 'ZZZZZ', 'the data file for this test should appear as a list item'

    # check for avatars: uploader won't be shown if they are not creator
    assert_select '.list_item_avatar' do
      assert_select 'a[href=?]', person_path(p2) do
        assert_select 'img'
      end
    end
  end

  test "shouldn't show hidden items in index" do
    login_as(:aaron)
    get :index, params: { page: 'all' }
    assert_response :success
    assert_equal assigns(:models).sort_by(&:id), assigns(:models).authorized_for('view', users(:aaron)).sort_by(&:id), "models haven't been authorized properly"
  end

  test 'should contain only model assays ' do
    login_as(:aaron)
    assay = assays(:metabolomics_assay)
    assert !assay.is_modelling?
    assay = assays(:modelling_assay_with_data_and_relationship)
    assert assay.is_modelling?
  end

  test 'correct title and text for associating a modelling analysis for new' do
    login_as(FactoryBot.create(:user))

    get :new
    assert_response :success
    assert_select 'div.association_step p', text: /You may select an existing editable #{I18n.t('assays.modelling_analysis')} to associate with this #{I18n.t('model')}./

    assert_select 'div.panel-heading', text: /#{I18n.t('assays.modelling_analysis').pluralize}/
    assert_select 'div#associate_assay_fold_content p', text: /The following #{I18n.t('assays.modelling_analysis').pluralize} are associated with this #{I18n.t('model')}:/
  end

  test 'correct title and text for associating a modelling analysis for edit' do
    model = FactoryBot.create :model
    login_as(model.contributor.user)

    get :edit, params: { id: model.id }
    assert_response :success
    assert_select 'div.association_step p', text: /You may select an existing editable #{I18n.t('assays.modelling_analysis')} to associate with this #{I18n.t('model')}./

    assert_select 'div.panel-heading', text: /#{I18n.t('assays.modelling_analysis').pluralize}/
    assert_select 'div#associate_assay_fold_content p', text: /The following #{I18n.t('assays.modelling_analysis').pluralize} are associated with this #{I18n.t('model')}:/
  end

  test 'fail gracefullly when trying to access a missing model' do
    get :show, params: { id: 99_999 }
    assert_response :not_found
  end

  test 'should get new as non admin' do
    get :new
    assert_response :success
    assert_select 'h1', text: "New #{I18n.t('model')}"
  end

  test 'should get new as admin' do
    login_as(FactoryBot.create(:admin).user)
    get :new
    assert_response :success
  end

  test 'should correctly handle bad data url' do
    stub_request(:any, 'http://sdfsdfkh.com/sdfsd.png').to_raise(SocketError)
    model = { title: 'Test', project_ids: [projects(:sysmo_project).id] }
    blob = { data_url: 'http://sdfsdfkh.com/sdfsd.png', original_filename: '', make_local_copy: '0' }
    assert_no_difference('Model.count') do
      assert_no_difference('ContentBlob.count') do
        post :create, params: { model: model, content_blobs: [blob], policy_attributes: valid_sharing }
      end
    end
    assert_not_nil flash.now[:error]
  end



  test 'should not create invalid model' do
    model = { title: 'Test' }
    assert_no_difference('Model.count') do
      assert_no_difference('ContentBlob.count') do
        post :create, params: { model: model, content_blobs: [{}], policy_attributes: valid_sharing }
      end
    end
    assert_not_nil flash.now[:error]
  end

  test 'content blobs preserved as orphans after validation error' do
    invalid_model = { title: 'Test' }
    blob1_params = { data: file_for_upload, data_url: '', original_filename: '', make_local_copy: '0' }
    blob2_params = { data: fixture_file_upload('little_file_v2.txt', 'text/plain'),
                     data_url: '', original_filename: '', make_local_copy: '0' }

    blobs_before = ContentBlob.where(asset_id: nil).pluck(:id)

    assert_no_difference('Model.count') do
      assert_difference('ContentBlob.count', 2) do
        post :create, params: { model: invalid_model, content_blobs: [blob1_params, blob2_params],
                                policy_attributes: valid_sharing }
      end
    end

    assert_response :success
    assert assigns(:model).errors.any?

    orphaned_blobs = ContentBlob.where(asset_id: nil).where.not(id: blobs_before)
    assert_equal 2, orphaned_blobs.count
    assert orphaned_blobs.all?(&:file_exists?), 'Orphaned blob files should exist on disk'
    assert_equal orphaned_blobs.map(&:id).sort, session[:orphaned_content_blob_ids].sort
  end

  test 'orphaned content blobs attached to model on successful resubmit after validation error' do
    orphan1 = FactoryBot.create(:content_blob, original_filename: 'file1.txt')
    orphan2 = FactoryBot.create(:content_blob, original_filename: 'file2.txt')
    orphan_ids = [orphan1.id, orphan2.id]

    assert_difference('Model.count', 1) do
      assert_no_difference('ContentBlob.count') do
        post :create, params: {
          model: valid_model,
          content_blobs: [{ data_url: '' }],
          retained_content_blob_ids: orphan_ids.map(&:to_s),
          policy_attributes: valid_sharing
        }, session: { orphaned_content_blob_ids: orphan_ids }
      end
    end

    assert_redirected_to model_path(assigns(:model))
    created_model = assigns(:model)

    orphan_ids.each do |id|
      blob = ContentBlob.find(id)
      assert_equal created_model.id, blob.asset_id
      assert_equal 'Model', blob.asset_type
      assert_equal 1, blob.asset_version
    end
  end

  test 'tampered retained_content_blob_ids not in session are not attached and model is not created' do
    other_persons_orphan = FactoryBot.create(:content_blob, original_filename: 'stolen.txt')

    assert_no_difference('Model.count') do
      post :create, params: {
        model: valid_model,
        content_blobs: [{ data_url: '' }],
        retained_content_blob_ids: [other_persons_orphan.id.to_s],
        policy_attributes: valid_sharing
      }
    end

    other_persons_orphan.reload
    assert_nil other_persons_orphan.asset_id, 'Tampered blob should not have been attached'
    assert_equal 'Please select a file to upload or provide a URL to the data.', flash.now[:error]
  end

  test 'associates assay' do
    login_as(:model_owner) # can edit assay_can_edit_by_my_first_sop_owner
    m = models(:teusink)
    original_assay = assays(:assay_with_a_model)

    assert_includes original_assay.models, m
    new_assay = assays(:modelling_assay)

    refute_includes new_assay.models, m

    put :update, params: { id: m, model: { title: m.title, assay_assets_attributes: [{ assay_id: new_assay.id.to_s }] } }

    assert_redirected_to model_path(m)
    m.reload
    original_assay.reload
    new_assay.reload
    refute_includes original_assay.models, m
    assert_includes new_assay.models, m
  end

  test 'should create model' do
    login_as(:model_owner)
    assay = assays(:modelling_assay)
    assert_difference('Model.count') do
      assert_difference('AssayAsset.count') do
        post :create, params: { model: valid_model.merge(assay_assets_attributes: [{ assay_id: assay.id}]), content_blobs: [{ data: file_for_upload }], policy_attributes: valid_sharing }
      end
    end

    assert_redirected_to model_path(assigns(:model))
    assay.reload
    assert_includes assay.models, assigns(:model)
  end

  test 'create a model with extended metadata' do
    cmt = FactoryBot.create(:simple_model_extended_metadata_type)

    person = FactoryBot.create(:person)
    login_as(person)

    assert_difference('ActivityLog.count') do
      assert_difference('Model.count') do
        assert_difference('Model::Version.count') do
          assert_difference('ContentBlob.count') do
            assert_difference('ExtendedMetadata.count') do
              post :create, params: { model: { title: 'Model', project_ids: [person.projects.first.id],
                                                  extended_metadata_attributes:{ extended_metadata_type_id: cmt.id,
                                                                                 data:{ 'age': 22,'name':'fred'}}},
                                      content_blobs: [{ data: file_for_upload }], policy_attributes: valid_sharing
              }
            end
          end
        end
      end
    end

    assert model = assigns(:model)
    cm = model.extended_metadata
    assert_equal cmt, cm.extended_metadata_type
    assert_equal 'fred',cm.get_attribute_value('name')
    assert_equal 22,cm.get_attribute_value('age')
    assert_nil cm.get_attribute_value('datetime')
  end

  test 'show and update a model with extended metadata' do
    cmt = FactoryBot.create(:simple_model_extended_metadata_type)

    person = FactoryBot.create(:person)
    login_as(person)

    cm = ExtendedMetadata.new(extended_metadata_type: cmt)
    cm.set_attribute_value('name', 'fred')
    cm.set_attribute_value('age', 22)
    model = FactoryBot.create(:model, contributor: person, policy: FactoryBot.create(:public_policy),
                              extended_metadata: cm)

    get :show, params: { id: model }
    assert_response :success

    assert_select 'div.extended_metadata',text:/fred/, count:1
    assert_select 'div.extended_metadata',text:/22/, count:1

    # test update
    old_id = cm.id
    assert_no_difference('Model.count') do
      assert_no_difference('ExtendedMetadata.count') do
        put :update, params: { id: model.id, model: { title: "new title",
                                                            extended_metadata_attributes: { extended_metadata_type_id: cmt.id, id: cm.id,
                                                                                            data: {
                                                                                              "age": 20,
                                                                                              "name": 'max'
                                                                                            } }
        }
        }
      end
    end


    assert new_model = assigns(:model)
    assert_equal 'new title', new_model.title
    assert_equal 'max', new_model.extended_metadata.get_attribute_value('name')
    assert_equal 20, new_model.extended_metadata.get_attribute_value('age')
    assert_equal old_id, new_model.extended_metadata.id
  end

  test 'missing sharing should default to private' do
    with_config_value 'default_all_visitors_access_type', Policy::NO_ACCESS do
      assert_difference('Model.count', 1) do
        assert_difference('ContentBlob.count', 1) do
          post :create, params: { model: valid_model, content_blobs: [{ data: file_for_upload }] }
        end
      end

      m = assigns(:model)
      assert m.valid?
      assert m.policy.valid?
      assert_equal Policy::NO_ACCESS, m.policy.access_type
      assert m.policy.permissions.blank?
    end
  end

  test 'should create model with mixture of blobs' do
    stub_request(:head, 'http://fair-dom.org/').to_return(status: 200, headers: { 'Content-Type' => 'text/html' })
    stub_request(:head, 'http://fair-dom.org/piccy.png').to_return(status: 200, headers: { 'Content-Type' => 'image/png' })
    person = FactoryBot.create(:person)
    login_as(person.user)
    project = person.projects.first
    refute_nil project
    content_blob1 = { data: file_for_upload, data_url: '', original_filename: '', make_local_copy: '0' }
    content_blob2 = { data: '', data_url: 'http://fair-dom.org', original_filename: '', make_local_copy: '0' }
    content_blob3 = { data: '', data_url: 'http://fair-dom.org/piccy.png', original_filename: '', make_local_copy: '0' }
    cbs = [content_blob1, content_blob2, content_blob3]
    assert_difference('Model.count') do
      assert_difference('ContentBlob.count', 3) do
        post :create, params: { model: { title: 'Test Create', project_ids: [project.id] }, content_blobs: cbs, policy_attributes: valid_sharing }
      end
    end

    assert_redirected_to model_path(model = assigns(:model))
    assert_equal 'Test Create', model.title
    assert_equal [project], model.projects
    assert_equal person, model.contributor
    assert_equal 3, model.content_blobs.count
    blob1 = model.content_blobs.first
    blob2 = model.content_blobs[1]
    blob3 = model.content_blobs.last
    assert_equal 'little_file_v2.txt', blob1.original_filename
    assert blob1.file_exists?

    assert_equal 'http://fair-dom.org', blob2.url
    refute blob2.file_exists?
    assert blob2.is_webpage?
    assert_equal 'text/html', blob2.content_type

    assert_equal 'http://fair-dom.org/piccy.png', blob3.url
    refute blob3.is_webpage?
    assert_equal 'image/png', blob3.content_type
  end

  test 'should create model with image' do
    login_as(:model_owner)
    assert_difference('Model.count') do
      assert_difference('ModelImage.count') do
        post :create, params: { model: valid_model, content_blobs: [{ data: file_for_upload }],
                                policy_attributes: valid_sharing,
                                model_image: { image_file: fixture_file_upload('file_picture.png', 'image/png') } }

        assert_redirected_to model_path(assigns(:model))
      end
    end

    model = assigns(:model)
    assert_equal 'file_picture.png', model.model_image.original_filename
    assert_equal 'image/png', model.model_image.content_type
  end

  test 'should create model with image even with blocked file uploads' do
    stub_request(:head, 'http://somehwere/model.sbml').to_return(status: 200, headers: { 'Content-Type' => 'text/xml' })
    with_config_value(:block_file_uploads, true) do
      login_as(:model_owner)
      assert_difference('Model.count') do
        assert_difference('ModelImage.count') do
          post :create, params: { model: valid_model, content_blobs: [{ data_url: 'http://somehwere/model.sbml' }],
                                  policy_attributes: valid_sharing,
                                  model_image: { image_file: fixture_file_upload('file_picture.png', 'image/png') } }

          assert_redirected_to model_path(assigns(:model))
        end
      end
    end

    model = assigns(:model)
    assert_equal 'file_picture.png', model.model_image.original_filename
    assert_equal 'image/png', model.model_image.content_type
  end

  test 'should create model with image and without content_blob' do
    login_as(:model_owner)
    assert_difference('Model.count') do
      assert_difference('ModelImage.count') do
        post :create, params: { model: valid_model, content_blobs: [{ data: ''}], policy_attributes: valid_sharing, model_image: { image_file: fixture_file_upload('file_picture.png', 'image/png') } }

        assert_redirected_to model_path(assigns(:model))
      end
    end

    model = assigns(:model)
    assert_equal 'Test', model.title
  end

  test 'should not create model without image and without content_blob' do
    login_as(:model_owner)
    assert_no_difference('Model.count') do
      post :create, params: { model: valid_model, content_blobs: [{ data: ''}], policy_attributes: valid_sharing }
    end
    assert_not_nil flash[:error]
  end

  test 'should create model version with image' do
    m = FactoryBot.create(:model, contributor: User.current_user.person)
    assert_difference('Model::Version.count', 1) do
      assert_difference('ModelImage.count') do
        post :create_version, params: { id: m, model: { title: m.title },
                                     content_blobs: [{ data: fixture_file_upload('little_file.txt') }],
                                     revision_comments: 'This is a new revision',
                                     model_image: { image_file: fixture_file_upload('file_picture.png', 'image/png') } }

        assert_redirected_to model_path(assigns(:model))
      end
    end

    m = Model.find(m.id)
    assert_equal 2, m.versions.size
    assert_equal 2, m.version
    assert_equal 1, m.content_blobs.size
    assert_equal 1, m.versions[1].content_blobs.size
    assert_equal 1, m.model_images.count
    assert_equal 'image/png', m.model_images[0].content_type
    assert_equal m.content_blobs, m.versions[1].content_blobs
    assert File.exist?(m.model_images[0].file_path)
    assert_equal 'little_file.txt', m.content_blobs.first.original_filename
    assert_equal 'little_file.txt', m.versions[1].content_blobs.first.original_filename
    assert_equal 'This is a new revision', m.versions[1].revision_comments
    assert_equal 'cronwright.xml', m.versions[0].content_blobs.first.original_filename
  end

  test 'should create model with import details' do
    user = FactoryBot.create :user
    login_as(user)
    model_details = valid_model
    model_details[:imported_source] = 'BioModels'
    model_details[:imported_url] = 'http://biomodels/model.xml'

    assert_difference('Model.count') do
      post :create, params: { model: model_details, content_blobs: [{ data: file_for_upload }], policy_attributes: valid_sharing, model_image: { image_file: fixture_file_upload('file_picture.png', 'image/png') } }
    end
    model = assigns(:model)
    assert_redirected_to model_path(model)
    assert_equal 'BioModels', model.imported_source
    assert_equal 'http://biomodels/model.xml', model.imported_url
    assert_equal user.person, model.contributor
  end

  test 'should create model with url' do
    model, blob = valid_model_with_url
    assert_difference('Model.count') do
      assert_difference('ContentBlob.count') do
        post :create, params: { model: model, content_blobs: [blob], policy_attributes: valid_sharing }
      end
    end
    model = assigns(:model)
    assert_redirected_to model_path(model)
    assert_equal users(:model_owner).person, model.contributor
    assert_equal 1, model.content_blobs.count
    assert !model.content_blobs.first.url.blank?
    assert model.content_blobs.first.data_io_object.nil?
    assert !model.content_blobs.first.file_exists?
    assert_equal 'sysmo-db-logo-grad2.png', model.content_blobs.first.original_filename
    assert_equal 'image/png', model.content_blobs.first.content_type
  end

  test 'should create model and store with url and store flag' do
    model_details, blob = valid_model_with_url
    blob[:make_local_copy] = '1'
    assert_difference('Model.count') do
      assert_difference('ContentBlob.count') do
        post :create, params: { model: model_details, content_blobs: [blob], policy_attributes: valid_sharing }
      end
    end
    model = assigns(:model)
    assert_redirected_to model_path(model)
    assert_equal users(:model_owner).person, model.contributor
    assert_equal 1, model.content_blobs.count
    assert !model.content_blobs.first.url.blank?
    assert_equal 'sysmo-db-logo-grad2.png', model.content_blobs.first.original_filename
    assert_equal 'image/png', model.content_blobs.first.content_type
  end

  test 'should add webpage with a 301 redirect' do
    # you need to stub out both the redirecting url and the forwarded location url
    stub_request(:head, 'http://news.bbc.co.uk').to_return(status: 301, headers: { 'Location' => 'http://bbc.co.uk/news' })
    stub_request(:head, 'http://bbc.co.uk/news').to_return(status: 200, headers: { 'Content-Type' => 'text/html' })
    model, blob = valid_model_with_url
    assert_difference('Model.count') do
      assert_difference('ContentBlob.count') do
        post :create, params: { model: model, content_blobs: [{ data_url: 'http://news.bbc.co.uk' }], policy_attributes: valid_sharing }
      end
    end
    model = assigns(:model)
    assert_redirected_to model_path(model)
    assert_equal users(:model_owner).person, model.contributor
    assert_equal 1, model.content_blobs.count
    assert_equal 'http://news.bbc.co.uk', model.content_blobs.first.url
    assert model.content_blobs.first.is_webpage?
  end

  test 'should create with preferred environment' do
    assert_difference('Model.count') do
      model = valid_model
      model[:recommended_environment_id] = recommended_model_environments(:jws).id
      post :create, params: { model: model, content_blobs: [{ data: file_for_upload }], policy_attributes: valid_sharing }
    end

    m = assigns(:model)
    assert m
    assert_equal 'JWS Online', m.recommended_environment.title
  end

  test 'should show model' do
    m = FactoryBot.create :model, policy: FactoryBot.create(:public_policy)
    assert_difference('ActivityLog.count') do
      get :show, params: { id: m }
    end

    assert_response :success

    assert_select 'div.box_about_actor' do
      assert_select 'strong', text: "1 item is associated with this #{I18n.t('model')}:"
      assert_select 'ul' do
        assert_select 'li', text: /cronwright.xml/
        assert_select 'li > span.subtle', text: '(XML document - 5.79 KB)'
      end
    end

    assert_select 'p.import_details', count: 0
  end

  test 'should show request contact button' do
    p1 = FactoryBot.create :person
    p2 = FactoryBot.create :person
    m = FactoryBot.create(:model, title: 'a model', creators: [p1,p2], contributor:User.current_user.person, policy: FactoryBot.create(:public_policy))

    assert_difference('ActivityLog.count') do
      get :show, params: { id: m }
    end

    assert_response :success
    assert_select '#buttons' do
      assert_select 'a', text: /Contact/, count: 1
    end
  end

  test 'should show model with multiple files' do
    m = FactoryBot.create :model_2_files, policy: FactoryBot.create(:public_policy)

    assert_difference('ActivityLog.count') do
      get :show, params: { id: m }
    end

    assert_response :success

    assert_select 'div.box_about_actor' do
      assert_select 'strong', text: "2 items are associated with this #{I18n.t('model')}:"
      assert_select 'ul' do
        assert_select 'li', text: /cronwright\.xml/
        assert_select 'li', text: /rightfield\.xls/
        assert_select 'li > span.subtle', text: '(XML document - 5.79 KB)'
        assert_select 'li > span.subtle', text: '(Spreadsheet - 9 KB)'
      end
    end
  end

  test 'should show model with import details' do
    m = FactoryBot.create :model, policy: FactoryBot.create(:public_policy), imported_source: 'Some place', imported_url: 'http://somewhere/model.xml'
    assert_difference('ActivityLog.count') do
      get :show, params: { id: m }
    end

    assert_response :success
    assert_select 'p.import_details', text: /This #{I18n.t('model')} was originally imported from/ do
      assert_select 'strong', text: 'Some place'
      assert_select "a[href=?][target='_blank']", 'http://somewhere/model.xml', text: 'http://somewhere/model.xml'
    end
  end

  test 'should show model with format and type' do
    m = models(:model_with_format_and_type)
    m.save
    get :show, params: { id: m }
    assert_response :success
  end

  test 'should get edit' do
    get :edit, params: { id: models(:teusink) }
    assert_response :success
    assert_select 'h1', text: /Editing #{I18n.t('model')}/
  end

  test 'publications included in form for model' do
    get :edit, params: { id: models(:teusink) }
    assert_response :success
    assert_select 'div#add_publications_form', true

    get :new
    assert_response :success
    assert_select 'div#add_publications_form', true
  end

  test 'should update model' do
    put :update, params: { id: models(:teusink).id, model: { title: 'a' } }
    assert_redirected_to model_path(assigns(:model))
  end

  test 'should update model with model type and format' do
    type = model_types(:ODE)
    format = model_formats(:SBML)
    put :update, params: { id: models(:teusink).id, model: { model_type_id: type.id, model_format_id: format.id } }
    assert assigns(:model)
    assert_equal type, assigns(:model).model_type
    assert_equal format, assigns(:model).model_format
  end

  test 'should destroy model' do
    assert_difference('Model.count', -1) do
      assert_no_difference('ContentBlob.count') do
        delete :destroy, params: { id: models(:teusink).id }
      end
    end

    assert_redirected_to models_path
  end

  def test_should_show_version
    m = FactoryBot.create(:model, contributor: User.current_user.person)
    m.save! # to force creation of initial version (fixtures don't include it)

    little_blob = FactoryBot.create(:little_file_content_blob)
    FactoryBot.create(:model_version_with_blob, model: m, content_blobs: [little_blob])

    m = Model.find(m.id)
    assert_equal 2, m.versions.size
    assert_equal 2, m.version
    assert_equal 1, m.versions[0].version
    assert_equal 2, m.versions[1].version

    get :show, params: { id: m }
    assert_select 'li', text: /little_file.txt/, count: 1
    assert_select 'li', text: /cronwright.xml/, count: 0

    get :show, params: { id: m, version: '2' }
    assert_select 'li', text: /little_file.txt/, count: 1
    assert_select 'li', text: /cronwright.xml/, count: 0

    get :show, params: { id: m, version: '1' }
    assert_select 'li', text: /little_file.txt/, count: 0
    assert_select 'li', text: /cronwright.xml/, count: 1
  end

  def test_should_create_new_version
    m = FactoryBot.create(:model, contributor:User.current_user.person)
    assert_equal 1,m.version
    assert_equal 1,m.versions[0].content_blobs.count
    assert m.versions[0].content_blobs.first.file_exists?
    assert_equal 'cronwright.xml',m.versions[0].content_blobs.first.original_filename

    assert_difference('Model::Version.count', 1) do
      post :create_version, params: { id: m, model: { title: m.title}, content_blobs: [{ data: fixture_file_upload('little_file.txt') }], revision_comments: 'This is a new revision' }
    end

    # check previous version isn't affected
    assert_equal 1,m.version
    assert_equal 1,m.versions[0].content_blobs.count
    assert m.versions[0].content_blobs.first.file_exists?
    assert_equal 'cronwright.xml', m.versions[0].content_blobs.first.original_filename

    assert_redirected_to model_path(m)
    assert assigns(:model)
    assert_not_nil flash[:notice]
    assert_nil flash[:error]

    m = Model.find(m.id)
    assert_equal 2, m.versions.size
    assert_equal 2, m.version
    assert_equal 1, m.content_blobs.size
    assert_equal m.content_blobs, m.versions[1].content_blobs
    assert_equal 'little_file.txt', m.content_blobs.first.original_filename
    assert_equal 'little_file.txt', m.versions[1].content_blobs.first.original_filename
    assert_equal 'cronwright.xml', m.versions[0].content_blobs.first.original_filename
    assert_equal 'This is a new revision', m.versions[1].revision_comments
  end

  def test_should_add_nofollow_to_links_in_show_page
    get :show, params: { id: models(:model_with_links_in_description) }
    assert_select 'div#description' do
      assert_select 'a[rel="nofollow"]'
    end
  end

  def test_update_should_not_overwrite_contributor
    login_as(:model_owner) # this user is a member of sysmo, and can edit this model
    model = models(:model_with_no_contributor)
    put :update, params: { id: model, model: { title: 'blah blah blah blah' } }
    updated_model = assigns(:model)
    assert_redirected_to model_path(updated_model)
    assert_equal 'blah blah blah blah', updated_model.title, 'Title should have been updated'
    assert_nil updated_model.contributor, 'contributor should still be nil'
  end

  test 'filtering by assay' do
    assay = assays(:metabolomics_assay)
    get :index, params: { filter: { assay: assay.id } }
    assert_response :success
  end

  test 'filtering by study' do
    study = studies(:metabolomics_study)
    get :index, params: { filter: { study: study.id } }
    assert_response :success
  end

  test 'filtering by investigation' do
    inv = investigations(:metabolomics_investigation)
    get :index, params: { filter: { investigation: inv.id } }
    assert_response :success
  end

  test 'filtering by project' do
    project = projects(:sysmo_project)
    get :index, params: { filter: { project: project.id } }
    assert_response :success
  end

  test 'filtering by person' do
    person = people(:person_for_model_owner)
    get :index, params: { filter: { contributor: person.id }, page: 'all' }
    assert_response :success
    m = models(:model_with_format_and_type)
    m2 = models(:model_with_different_owner)
    assert_select 'div.list_items_container' do
      assert_select 'a', text: m.title, count: 1
      assert_select 'a', text: m2.title, count: 0
    end
  end

  test 'should not be able to update sharing without manage rights' do
    login_as(:quentin)
    user = users(:quentin)
    model = models(:model_with_links_in_description)

    assert model.can_edit?(user), 'sop should be editable but not manageable for this test'
    assert !model.can_manage?(user), 'sop should be editable but not manageable for this test'
    assert_equal Policy::EDITING, model.policy.access_type, 'data file should have an initial policy with access type for editing'
    put :update, params: { id: model, model: { title: 'new title' }, policy_attributes: { access_type: Policy::NO_ACCESS } }
    assert_redirected_to model_path(model)
    model.reload

    assert_equal 'new title', model.title
    assert_equal Policy::EDITING, model.policy.access_type, 'policy should not have been updated'
  end

  test 'owner should be able to update sharing' do
    login_as(:model_owner)
    user = users(:model_owner)
    model = models(:model_with_links_in_description)

    assert model.can_edit?(user), 'sop should be editable and manageable for this test'
    assert model.can_manage?(user), 'sop should be editable and manageable for this test'
    assert_equal Policy::EDITING, model.policy.access_type, 'data file should have an initial policy with access type for editing'
    put :update, params: { id: model, model: { title: 'new title' }, policy_attributes: { access_type: Policy::NO_ACCESS } }
    assert_redirected_to model_path(model)
    model.reload
    assert_equal 'new title', model.title
    assert_equal Policy::NO_ACCESS, model.policy.access_type, 'policy should have been updated'
  end

  test "owner should be able to choose policy 'share with everyone' when creating a model" do
    model = { title: 'Test', project_ids: [User.current_user.person.projects.first.id] }
    post :create, params: { model: model, content_blobs: [{ data: file_for_upload }], policy_attributes: { access_type: Policy::VISIBLE } }

    assert created_model = assigns(:model)
    assert_redirected_to model_path(created_model)
    assert_equal users(:model_owner).person, created_model.contributor

    assert_equal Policy::VISIBLE, created_model.policy.access_type
  end

  test "owner should be able to choose policy 'share with everyone' when updating a model" do
    login_as(:model_owner)
    user = users(:model_owner)
    model = FactoryBot.create(:model, contributor: user.person)
    assert model.can_edit?(user), 'model should be editable and manageable for this test'
    assert model.can_manage?(user), 'model should be editable and manageable for this test'
    assert_equal Policy::NO_ACCESS, model.policy.access_type, 'data file should have an initial policy with access type of no access'
    put :update, params: { id: model, model: { title: 'new title' }, policy_attributes: { access_type: Policy::VISIBLE } }
    assert_redirected_to model_path(model)
    model.reload

    assert_equal 'new title', model.title
    assert_equal Policy::VISIBLE, model.policy.access_type, 'policy should have been updated to visible'
  end

  test 'update with ajax only applied when viewable' do
    p = FactoryBot.create :person
    p2 = FactoryBot.create :person
    viewable_model = FactoryBot.create :model, contributor: p2, policy: FactoryBot.create(:publicly_viewable_policy)
    dummy_model = FactoryBot.create :model

    login_as p.user

    assert viewable_model.can_view?(p.user)
    assert !viewable_model.can_edit?(p.user)

    golf = FactoryBot.create :tag, annotatable: dummy_model, source: p2, value: 'golf'

    post :update_annotations_ajax, xhr: true, params: { id: viewable_model, tag_list: golf.value.text }

    viewable_model.reload

    assert_equal ['golf'], viewable_model.annotations.collect { |a| a.value.text }

    private_model = FactoryBot.create :model, contributor: p2, policy: FactoryBot.create(:private_policy)

    assert !private_model.can_view?(p.user)
    assert !private_model.can_edit?(p.user)

    post :update_annotations_ajax, xhr: true, params: { id: private_model, tag_list: golf.value.text }

    private_model.reload
    assert private_model.annotations.empty?
  end

  test 'update tags with ajax' do
    p = FactoryBot.create :person

    login_as p.user

    p2 = FactoryBot.create :person
    model = FactoryBot.create :model, contributor: p

    assert model.annotations.empty?, 'this model should have no tags for the test'

    golf = FactoryBot.create :tag, annotatable: model, source: p2.user, value: 'golf'
    FactoryBot.create :tag, annotatable: model, source: p2.user, value: 'sparrow'

    model.reload

    assert_equal %w(golf sparrow), model.annotations.collect { |a| a.value.text }.sort
    assert_equal [], model.annotations.select { |a| a.source == p.user }.collect { |a| a.value.text }.sort
    assert_equal %w(golf sparrow), model.annotations.select { |a| a.source == p2.user }.collect { |a| a.value.text }.sort

    post :update_annotations_ajax, xhr: true, params: { id: model, tag_list: "soup,#{golf.value.text}" }

    model.reload

    assert_equal %w(golf soup sparrow), model.annotations.collect { |a| a.value.text }.uniq.sort
    assert_equal %w(golf soup), model.annotations.select { |a| a.source == p.user }.collect { |a| a.value.text }.sort
    assert_equal %w(golf sparrow), model.annotations.select { |a| a.source == p2.user }.collect { |a| a.value.text }.sort
  end

  test 'do publish' do
    model = FactoryBot.create(:model, contributor: users(:model_owner).person, policy: FactoryBot.create(:private_policy))
    assert model.can_manage?, 'The model must be manageable for this test to succeed'
    post :publish, params: { id: model }
    assert_response :redirect
    assert_nil flash[:error]
    assert_not_nil flash[:notice]
  end

  test 'do not publish if not can_manage?' do
    model = FactoryBot.create(:model, contributor: users(:model_owner).person, policy: FactoryBot.create(:private_policy))
    login_as(:quentin)
    assert !model.can_manage?, 'The model must not be manageable for this test to succeed'
    post :publish, params: { id: model }
    assert_redirected_to :root
    assert_not_nil flash[:error]
    assert_nil flash[:notice]
  end

  test 'removing an asset should not break show pages for items that have attribution relationships referencing it' do
    model = FactoryBot.create :model, contributor: User.current_user.person
    disable_authorization_checks do
      attribution = FactoryBot.create :model
      model.relationships.create other_object: attribution, predicate: Relationship::ATTRIBUTED_TO
      model.save!
      attribution.destroy
    end

    get :show, params: { id: model.id }
    assert_response :success

    model.reload
    assert model.relationships.empty?
  end

  test 'should set the other creators ' do
    model = models(:teusink)
    assert model.can_manage?, 'The sop must be manageable for this test to succeed'
    put :update, params: { id: model, model: { other_creators: 'marry queen' } }
    model.reload
    assert_equal 'marry queen', model.other_creators
  end

  test 'should show the other creators on the model index' do
    model = models(:teusink)
    model.other_creators = 'another creator'
    model.save
    get :index, params: { page: 'T' }

    assert_select 'p.list_item_attribute', text: /, another creator/, count: 1
  end

  test 'should show sycamore button for sbml' do
    with_config_value :sycamore_enabled, true do
      model = FactoryBot.create :teusink_model
      login_as(model.contributor)
      get :show, params: { id: model.id }
      assert_response :success
      assert_select 'a', text: /Simulate #{I18n.t('model')} on Sycamore/
    end
  end

  test 'should submit_to_sycamore' do
    with_config_value :sycamore_enabled, true do
      model = FactoryBot.create :teusink_model
      login_as(model.contributor)
      post :submit_to_sycamore, xhr: true, params: { id: model.id, version: model.version }
      assert_response :success
      assert @response.body.include?("$j('#sycamore-form')[0].submit();")
    end
  end

  test 'should not submit_to_sycamore if sycamore is disable' do
    with_config_value :sycamore_enabled, false do
      model = FactoryBot.create :teusink_model
      login_as(model.contributor)
      post :submit_to_sycamore, xhr: true, params: { id: model.id, version: model.version }
      assert @response.body.include?('Interaction with Sycamore is currently disabled')
    end
  end

  test 'should not submit_to_sycamore if model is not downloadable' do
    with_config_value :sycamore_enabled, true do
      model = FactoryBot.create :teusink_model
      login_as(:quentin)
      assert !model.can_download?

      post :submit_to_sycamore, xhr: true, params: { id: model.id, version: model.version }
      assert @response.body.include?("You are not allowed to simulate this #{I18n.t('model')} with Sycamore")
    end
  end

  test 'should show the other creators in uploader and creators box' do
    model = models(:teusink)
    model.other_creators = 'another creator'
    model.save
    get :show, params: { id: model }

    assert_select '#author-box .additional-credit', text: 'another creator', count: 1
  end

  test 'should create new model version based on content_blobs of previous version' do
    m = FactoryBot.create(:model_2_files, policy: FactoryBot.create(:private_policy))

    assert_equal 1,m.version
    assert_equal 2,m.versions[0].content_blobs.count
    assert m.versions[0].content_blobs[0].file_exists?
    assert m.versions[0].content_blobs[1].file_exists?
    assert_equal 'cronwright.xml', m.versions[0].content_blobs.first.original_filename

    retained_content_blob = m.content_blobs.first
    login_as(m.contributor)
    assert_difference('Model::Version.count', 1) do
      post :create_version, params: { id: m, model: { title: m.title }, content_blobs: [{ data: file_for_upload }], retained_content_blob_ids: [retained_content_blob.id] }
    end

    # check previous version isn't affected
    assert_equal 1,m.version
    assert_equal 2,m.versions[0].content_blobs.count
    assert m.versions[0].content_blobs[0].file_exists?
    assert m.versions[0].content_blobs[1].file_exists?
    assert_equal 'cronwright.xml', m.versions[0].content_blobs.first.original_filename

    assert_redirected_to model_path(m)
    assert assigns(:model)

    m = Model.find(m.id)
    assert_equal 2, m.versions.size
    assert_equal 2, m.version
    content_blobs = m.content_blobs
    assert_equal 2, content_blobs.size
    assert !content_blobs.include?(retained_content_blob)
    assert content_blobs.collect(&:original_filename).include?(retained_content_blob.original_filename)
  end

  test 'should have -View content- button on the model containing one inline viewable file' do

    one_file_model = FactoryBot.create(:doc_model, policy: FactoryBot.create(:all_sysmo_downloadable_policy))
    assert_equal 1, one_file_model.content_blobs.count
    assert one_file_model.content_blobs.first.is_content_viewable?
    get :show, params: { id: one_file_model.id }
    assert_response :success
    assert_select '#buttons a', text: /View content/, count: 1

    multiple_files_model = FactoryBot.create(:model,
                                   content_blobs: [FactoryBot.create(:doc_content_blob), FactoryBot.create(:content_blob)],
                                   policy: FactoryBot.create(:all_sysmo_downloadable_policy))
    assert_equal 2, multiple_files_model.content_blobs.count
    assert multiple_files_model.content_blobs.first.is_content_viewable?
    get :show, params: { id: multiple_files_model.id }
    assert_response :success
    assert_select '#buttons a', text: /View content/, count: 0

  end

  test 'compare versions' do
    # just compares with itself for now
    model = FactoryBot.create :model, contributor: User.current_user.person
    assert model.contains_sbml?, 'model should contain sbml'
    assert model.can_download?, 'should be able to download'

    get :compare_versions, params: { id: model, other_version: model.versions.last.version }
    assert_response :success
    assert_select 'div.bives_output ul li', text: /Both documents have same Level\/Version:/, count: 1
  end

  test 'cannot compare versions if you cannot download' do
    model = FactoryBot.create(:model, contributor: FactoryBot.create(:person), policy: FactoryBot.create(:publicly_viewable_policy))
    assert model.can_view?, 'should be able to view this model'
    assert !model.can_download?, 'should not be able to download this model'
    get :compare_versions, params: { id: model, other_version: model.versions.last.version }
    assert_response :redirect
    refute_nil flash[:error]
  end

  test 'compare versions option on page' do
    p  = FactoryBot.create(:person)
    login_as(p)

    model = FactoryBot.create(:teusink_model, contributor: p, policy: FactoryBot.create(:public_policy))
    model.save_as_new_version
    FactoryBot.create(:cronwright_model_content_blob, asset_version: model.version, asset: model)
    model.reload
    assert_equal 2, model.version
    assert model.can_download?
    assert_equal 2, model.versions.count(&:contains_sbml?)
    get :show, params: { id: model }
    assert_response :success
    (model.versions - [model.latest_version]).each do |version|
      assert_select 'a.btn[href=?]', compare_versions_model_path(model, version: model.version, other_version: version.version)
    end
  end

  test 'compare versions option not shown when not downloadable' do
    p  = FactoryBot.create(:person)
    login_as(FactoryBot.create(:person))
    model = FactoryBot.create(:teusink_model, contributor: p, policy: FactoryBot.create(:publicly_viewable_policy))
    disable_authorization_checks do
      model.save_as_new_version
      FactoryBot.create(:cronwright_model_content_blob, asset_version: model.version, asset: model)
    end

    model.reload
    assert_equal 2, model.version
    refute model.can_download?

    assert_equal 2, model.versions.count(&:contains_sbml?)
    get :show, params: { id: model }
    assert_response :success

    (model.versions - [model.latest_version]).each do |version|
      assert_select 'a.btn[href=?]', compare_versions_model_path(model, other_version: version.version, version: model.version), count: 0
    end
  end

  test 'cannot compare with a hidden version' do
    person = FactoryBot.create(:person)
    model = FactoryBot.create(:teusink_model, contributor: person, policy: FactoryBot.create(:downloadable_public_policy))
    disable_authorization_checks do
      model.save_as_new_version
      FactoryBot.create(:cronwright_model_content_blob, asset_version: model.version, asset: model)
      model.find_version(1).update!(visibility: :private)
    end
    model.reload
    assert_equal 2, model.version
    assert model.can_download?(nil)
    refute model.find_version(1).visible?(nil)
    assert model.find_version(2).visible?(nil)

    logout
    get :compare_versions, params: { id: model, version: 2, other_version: 1 }
    assert_redirected_to model_path(model, version: 2)
    refute_nil flash[:error]
    assert_nil assigns(:comparison_html)

    login_as(FactoryBot.create(:person))
    get :compare_versions, params: { id: model, version: 2, other_version: 1 }
    assert_redirected_to model_path(model, version: 2)
    assert_nil assigns(:comparison_html)

    login_as(person)
    get :compare_versions, params: { id: model, version: 2, other_version: 1 }
    assert_response :success
    assert_equal 1, assigns(:other_version).version
  end

  test 'gracefully handle error when other version missing' do
    model = FactoryBot.create :model, contributor: User.current_user.person
    assert model.contains_sbml?, 'model should contain sbml'
    assert model.can_download?, 'should be able to download'

    get :compare_versions, params: { id: model }
    assert_redirected_to model_path(model, version: model.version)
    refute_nil flash[:error]
  end

  test 'should show SBML format for model that contains sbml and format not specified' do
    model = FactoryBot.create(:teusink_model, policy: FactoryBot.create(:public_policy), model_format: nil)
    assert model.contains_sbml?
    get :show, params: { id: model.id }
    assert_response :success
    assert_select '#format_info' do
      assert_select '#model_format', text: /SBML/i
    end
  end

  test 'should display null license text' do
    model = FactoryBot.create :model, policy: FactoryBot.create(:public_policy)

    get :show, params: { id: model }

    assert_select '.panel .panel-body span#null_license', text: I18n.t('null_license')
  end

  test 'should display license' do
    model = FactoryBot.create :model, license: 'CC-BY-4.0', policy: FactoryBot.create(:public_policy)

    get :show, params: { id: model }

    assert_select '.panel .panel-body a', text: 'Creative Commons Attribution 4.0 International (CC-BY-4.0)'
  end

  test 'should display license for current version' do
    model = FactoryBot.create :model, license: 'CC-BY-4.0', policy: FactoryBot.create(:public_policy)
    modelv = FactoryBot.create :model_version_with_blob, model: model

    model.update license: 'CC0-1.0'

    get :show, params: { id: model, version: 1 }
    assert_response :success
    assert_select '.panel .panel-body a', text: 'Creative Commons Attribution 4.0 International (CC-BY-4.0)'

    get :show, params: { id: model, version: modelv.version }
    assert_response :success
    assert_select '.panel .panel-body a', text: 'Creative Commons Zero v1.0 Universal (CC0-1.0)'
  end

  test 'should update license' do
    user = users(:model_owner)
    login_as(user)
    model = models(:teusink_with_space)

    assert_nil model.license

    put :update, params: { id: model, model: { license: 'CC-BY-SA-4.0' } }

    assert_response :redirect

    get :show, params: { id: model }
    assert_select '.panel .panel-body a', text: 'Creative Commons Attribution Share Alike 4.0 International (CC-BY-SA-4.0)'
    assert_equal 'CC-BY-SA-4.0', assigns(:model).license
  end

  test 'programme models through nested routing' do
    assert_routing 'programmes/2/models', { controller: 'models', action: 'index', programme_id: '2' }
    programme = FactoryBot.create(:programme)
    model = FactoryBot.create(:model, projects: programme.projects, policy: FactoryBot.create(:public_policy))
    model2 = FactoryBot.create(:model, policy: FactoryBot.create(:public_policy))

    get :index, params: { programme_id: programme.id }

    assert_response :success
    assert_select 'div.list_item_title' do
      assert_select 'a[href=?]', model_path(model), text: model.title
      assert_select 'a[href=?]', model_path(model2), text: model2.title, count: 0
    end
  end

  test 'can get citation for model with DOI' do
    doi_citation_mock
    model = FactoryBot.create(:model, policy: FactoryBot.create(:public_policy))

    login_as(model.contributor)

    get :show, params: { id: model }
    assert_response :success
    assert_select '#citation', text: /Bacall, F/, count:0

    model.latest_version.update_attribute(:doi,'doi:10.1.1.1/xxx')

    get :show, params: { id: model }
    assert_response :success
    assert_select '#citation', text: /Bacall, F/, count:1
  end

  test 'associated with assay_ids params' do
    person = User.current_user.person
    good_assay=FactoryBot.create(:modelling_assay,contributor:person)
    good_assay2=FactoryBot.create(:modelling_assay,contributor:person)
    bad_assay=FactoryBot.create(:modelling_assay, contributor:FactoryBot.create(:person))
    bad_assay2=FactoryBot.create(:experimental_assay, contributor:person)

    assert good_assay.can_edit?
    assert good_assay2.can_edit?
    refute bad_assay.can_edit?
    assert bad_assay2.can_edit?

    assert good_assay.is_modelling?
    assert good_assay2.is_modelling?
    assert bad_assay.is_modelling?
    refute bad_assay2.is_modelling?


    ids = [good_assay,good_assay2,bad_assay,bad_assay2].collect(&:id).collect(&:to_s)

    id_params = ids.collect{|id| {assay_id: id} }

    get :new, params: {model: {assay_assets_attributes: id_params } }

    assert_response :success

    model = assigns(:model)
    refute_empty model.assay_assets.collect(&:assay)
    assert_equal [good_assay,good_assay2].collect(&:id).sort, model.assay_assets.collect(&:assay).collect(&:id).sort

    # dirty way to check that they end up in the embedded JSON script block.
    # Cannot test the elements itself as the javascript needs to execute first
    assert_select "#assay_asset_list" do
      assert_select "script[type='application/json']", count:1 do |elements|
        json = JSON.parse(elements.first.children.text)
        ids = json.collect{|x| x["assay"]["id"]}
        assert_equal [good_assay.id,good_assay2.id].sort,ids.sort

      end
    end
  end

  test 'manage menu item appears according to permission' do
    check_manage_edit_menu_for_type('model')
  end

  test 'publish menu items appears according to status and permission' do
    check_publish_menu_for_type('model')
  end

  test 'can access manage page with manage rights' do
    person = FactoryBot.create(:person)
    model = FactoryBot.create(:model, contributor:person)
    login_as(person)
    assert model.can_manage?
    get :manage, params: {id: model}
    assert_response :success

    # check the project form exists, studies and assays don't have this
    assert_select 'div#add_projects_form', count:1

    # check sharing form exists
    assert_select 'div#sharing_form', count:1

    # should be a temporary sharing link
    assert_select 'div#temporary_links', count:1

    assert_select 'div#author-form', count:1
  end

  test 'cannot access manage page with edit rights' do
    person = FactoryBot.create(:person)
    model = FactoryBot.create(:model, policy:FactoryBot.create(:private_policy, permissions:[FactoryBot.create(:permission, contributor:person, access_type:Policy::EDITING)]))
    login_as(person)
    assert model.can_edit?
    refute model.can_manage?
    get :manage, params: {id:model}
    assert_redirected_to model
    refute_nil flash[:error]
  end

  test 'manage_update' do
    proj1=FactoryBot.create(:project)
    proj2=FactoryBot.create(:project)
    person = FactoryBot.create(:person,project:proj1)
    other_person = FactoryBot.create(:person)
    person.add_to_project_and_institution(proj2,person.institutions.first)
    person.save!
    other_creator = FactoryBot.create(:person,project:proj1)
    other_creator.add_to_project_and_institution(proj2,other_creator.institutions.first)
    other_creator.save!

    model = FactoryBot.create(:model, contributor:person, projects:[proj1], policy:FactoryBot.create(:private_policy))

    login_as(person)
    assert model.can_manage?

    patch :manage_update, params: {id: model,
                                   model: {
                                       creator_ids: [other_creator.id],
                                       project_ids: [proj1.id, proj2.id]
                                   },
                                   policy_attributes: {access_type: Policy::VISIBLE, permissions_attributes: {'1' => {contributor_type: 'Person', contributor_id: other_person.id, access_type: Policy::MANAGING}}
                                   }}

    assert_redirected_to model

    model.reload
    assert_equal [proj1,proj2],model.projects.sort_by(&:id)
    assert_equal [other_creator],model.creators
    assert_equal Policy::VISIBLE,model.policy.access_type
    assert_equal 1,model.policy.permissions.count
    assert_equal other_person,model.policy.permissions.first.contributor
    assert_equal Policy::MANAGING,model.policy.permissions.first.access_type

  end

  test 'manage_update fails without manage rights' do
    proj1=FactoryBot.create(:project)
    proj2=FactoryBot.create(:project)
    person = FactoryBot.create(:person, project:proj1)
    person.add_to_project_and_institution(proj2,person.institutions.first)
    person.save!

    other_person = FactoryBot.create(:person)

    other_creator = FactoryBot.create(:person,project:proj1)
    other_creator.add_to_project_and_institution(proj2,other_creator.institutions.first)
    other_creator.save!

    model = FactoryBot.create(:model, projects:[proj1], policy:FactoryBot.create(:private_policy,
                                                                     permissions:[FactoryBot.create(:permission,contributor:person, access_type:Policy::EDITING)]))

    login_as(person)
    refute model.can_manage?
    assert model.can_edit?

    assert_equal [proj1],model.projects
    assert_empty model.creators

    patch :manage_update, params: {id: model,
                                   model: {
                                       creator_ids: [other_creator.id],
                                       project_ids: [proj1.id, proj2.id]
                                   },
                                   policy_attributes: {access_type: Policy::VISIBLE, permissions_attributes: {'1' => {contributor_type: 'Person', contributor_id: other_person.id, access_type: Policy::MANAGING}}
                                   }}

    refute_nil flash[:error]

    model.reload
    assert_equal [proj1],model.projects
    assert_empty model.creators
    assert_equal Policy::PRIVATE,model.policy.access_type
    assert_equal 1,model.policy.permissions.count
    assert_equal person,model.policy.permissions.first.contributor
    assert_equal Policy::EDITING,model.policy.permissions.first.access_type
  end

  test 'preserves DOI on update' do
    model = FactoryBot.create(:teusink_model)
    model.latest_version.update_column(:doi, '10.1000/doi/1')
    login_as(model.contributor)

    put :update, params: { id: model.id, model: { title: 'testy' } }

    assert_equal '10.1000/doi/1', model.latest_version.reload.doi
  end

  test 'should create with discussion link' do
    person = FactoryBot.create(:person)
    login_as(person)
    model =  {title: 'Model', project_ids: [person.projects.first.id], discussion_links_attributes:[{url: "http://www.slack.com/", label:'the slack about this model'}]}
    assert_difference('AssetLink.discussion.count') do
      assert_difference('Model.count') do
        assert_difference('ContentBlob.count') do
          post :create, params: {model: model, content_blobs: [{ data: file_for_upload }], policy_attributes: { access_type: Policy::VISIBLE }}
        end
      end
    end
    model = assigns(:model)
    assert_equal 'http://www.slack.com/', model.discussion_links.first.url
    assert_equal 'the slack about this model', model.discussion_links.first.label
    assert_equal AssetLink::DISCUSSION, model.discussion_links.first.link_type
  end

  test 'should show discussion link' do
    asset_link = FactoryBot.create(:discussion_link)
    model = FactoryBot.create(:model, discussion_links: [asset_link], policy: FactoryBot.create(:public_policy, access_type: Policy::VISIBLE))
    get :show, params: { id: model }
    assert_response :success
    assert_select 'div.panel-heading', text: /Discussion Channel/, count: 1
  end

  test 'should update model with new discussion link' do
    person = FactoryBot.create(:person)
    model = FactoryBot.create(:model, contributor: person)
    login_as(person)
    assert_nil model.discussion_links.first
    assert_difference('AssetLink.discussion.count') do
      assert_difference('ActivityLog.count') do
        put :update, params: { id: model.id, model: { discussion_links_attributes:[{url: "http://www.slack.com/"}] }  }
      end
    end
    assert_redirected_to model_path(model = assigns(:model))
    assert_equal 'http://www.slack.com/', model.discussion_links.first.url
  end

  test 'should update model with edited discussion link' do
    person = FactoryBot.create(:person)
    model = FactoryBot.create(:model, contributor: person, discussion_links:[FactoryBot.create(:discussion_link)])
    login_as(person)
    assert_equal 1,model.discussion_links.count
    assert_no_difference('AssetLink.discussion.count') do
      assert_difference('ActivityLog.count') do
        put :update, params: { id: model.id, model: { discussion_links_attributes:[{id:model.discussion_links.first.id, url: "http://www.wibble.com/"}] } }
      end
    end
    model = assigns(:model)
    assert_redirected_to model_path(model)
    assert_equal 1,model.discussion_links.count
    assert_equal 'http://www.wibble.com/', model.discussion_links.first.url
  end

  test 'should destroy related assetlink when the discussion link is removed ' do
    person = FactoryBot.create(:person)
    login_as(person)
    asset_link = FactoryBot.create(:discussion_link)
    model = FactoryBot.create(:model, discussion_links: [asset_link], policy: FactoryBot.create(:public_policy, access_type: Policy::VISIBLE), contributor: person)
    assert_difference('AssetLink.discussion.count', -1) do
      put :update, params: { id: model.id, model: { discussion_links_attributes:[{id: asset_link.id, _destroy:'1'}] } }
    end
    assert_redirected_to model_path(model = assigns(:model))
    assert_empty model.discussion_links
  end

  test 'do not get index if feature disabled' do
    with_config_value(:models_enabled, false) do
      get :index
      assert_redirected_to root_path
      assert flash[:error].include?('disabled')
    end
  end

  test 'show run count for simulatable model' do
    model = FactoryBot.create(:teusink_model, policy: FactoryBot.create(:public_policy))

    get :show, params: { id: model }

    assert_select '#usage_count' do
      assert_select 'strong', text: /Downloads/, count: 1
      assert_select 'strong', text: /Runs/, count: 1
    end
  end

  test 'do not show run count for non-simulatable model' do
    model = FactoryBot.create(:non_sbml_xml_model, policy: FactoryBot.create(:public_policy))

    get :show, params: { id: model }

    assert_select '#usage_count' do
      assert_select 'strong', text: /Downloads/, count: 1
      assert_select 'strong', text: /Runs/, count: 0
    end
  end

  private

  def valid_model
    { title: 'Test', project_ids: [User.current_user.person.projects.first.id] }
  end

  def valid_model_with_url
    mock_remote_file "#{Rails.root}/test/fixtures/files/file_picture.png", 'http://www.sysmo-db.org/images/sysmo-db-logo-grad2.png'
    [{ title: 'Test', project_ids: [projects(:sysmo_project).id] }, { data_url: 'http://www.sysmo-db.org/images/sysmo-db-logo-grad2.png', original_filename: 'sysmo-db-logo-grad2.png', make_local_copy: '0' }]
  end

  def doi_citation_mock
    stub_request(:get, /(https?:\/\/)?(dx\.)?doi\.org\/.+/)
        .with(headers: { 'Accept' => 'application/vnd.citationstyles.csl+json' })
        .to_return(body: File.new("#{Rails.root}/test/fixtures/files/mocking/doi_metadata.json"), status: 200)

    stub_request(:get, 'https://doi.org/10.5072/test')
        .with(headers: { 'Accept' => 'application/vnd.citationstyles.csl+json' })
        .to_return(body: File.new("#{Rails.root}/test/fixtures/files/mocking/doi_metadata.json"), status: 200)

    stub_request(:get, 'https://doi.org/10.5072/broken')
        .with(headers: { 'Accept' => 'application/vnd.citationstyles.csl+json' })
        .to_return(body: File.new("#{Rails.root}/test/fixtures/files/mocking/broken_doi_metadata_response.html"), status: 200)
  end

end
