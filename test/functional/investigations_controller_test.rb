require 'test_helper'

class InvestigationsControllerTest < ActionController::TestCase

  include AuthenticatedTestHelper
  include SharingFormTestHelper
  include GeneralAuthorizationTestCases

  def setup
    login_as(:quentin)
  end

  def with_single_page_enabled(&block)
    with_config_values(project_single_page_enabled: true, isa_json_compliance_enabled: true, &block)
  end

  test 'should return 406 when requesting RDF, as there is no schema.org description' do
    item = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))
    assert item.can_view?

    get :show, params: { id: item, format: :rdf }

    assert_response :not_acceptable
  end

  def test_title
    get :index
    assert_select 'title', text: I18n.t('investigation').pluralize, count: 1
  end

  test 'should show index' do
    get :index
    assert_response :success
    assert_not_nil assigns(:investigations)
  end

  test 'should respond to ro for research object' do
    inv = FactoryBot.create :investigation, contributor: User.current_user.person
    get :show, params: { id: inv, format: 'ro' }
    assert_response :success
    assert_equal "attachment; filename=\"investigation-#{inv.id}.ro.zip\"; filename*=UTF-8''investigation-#{inv.id}.ro.zip", @response.header['Content-Disposition']
    assert_equal 'application/vnd.wf4ever.robundle+zip', @response.header['Content-Type']
    assert @response.header['Content-Length'].to_i > 10
  end

  test 'should show aggregated publications linked to assay' do
    person = FactoryBot.create(:person)
    study=nil
    User.with_current_user(person.user) do
      assay1 = FactoryBot.create :assay, policy: FactoryBot.create(:public_policy),contributor:person
      assay2 = FactoryBot.create :assay, policy: FactoryBot.create(:public_policy),contributor:person

      pub1 = FactoryBot.create :publication, title: 'pub 1',contributor:person, publication_type: FactoryBot.create(:journal)
      pub2 = FactoryBot.create :publication, title: 'pub 2',contributor:person, publication_type: FactoryBot.create(:journal)
      pub3 = FactoryBot.create :publication, title: 'pub 3',contributor:person, publication_type: FactoryBot.create(:journal)
      FactoryBot.create :relationship, subject: assay1, predicate: Relationship::RELATED_TO_PUBLICATION, other_object: pub1
      FactoryBot.create :relationship, subject: assay1, predicate: Relationship::RELATED_TO_PUBLICATION, other_object: pub2

      FactoryBot.create :relationship, subject: assay2, predicate: Relationship::RELATED_TO_PUBLICATION, other_object: pub2
      FactoryBot.create :relationship, subject: assay2, predicate: Relationship::RELATED_TO_PUBLICATION, other_object: pub3

      investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy),contributor:person)
      study = FactoryBot.create(:study, policy: FactoryBot.create(:public_policy),
                                assays: [assay1, assay2],
                                investigation: investigation,contributor:person)
    end


    get :show, params: { id: study.investigation.id }
    assert_response :success

    assert_select 'ul.nav-pills' do
      assert_select 'a', text: 'Publications (3)', count: 1
    end
  end

  test 'should show draggable icon in index' do
    get :index
    assert_response :success
    investigations = assigns(:investigations)
    first_investigations = investigations.first
    assert_not_nil first_investigations
    assert_select 'a[data-favourite-url=?]', add_favourites_path(resource_id: first_investigations.id,
                                                                 resource_type: first_investigations.class.name)
  end

  test 'should show item' do
    get :show, params: { id: investigations(:metabolomics_investigation) }
    assert_response :success
    assert_not_nil assigns(:investigation)
  end

  test 'should show new' do
    get :new
    assert_response :success
    assert assigns(:investigation)
  end

  test "logged out user can't see new" do
    logout
    get :new
    assert_redirected_to investigations_path
  end

  test 'should show edit' do
    get :edit, params: { id: investigations(:metabolomics_investigation) }
    assert_response :success
    assert assigns(:investigation)
  end

  test 'cancel button on edit redirects to single page for ISA-JSON compliant investigations' do
    with_single_page_enabled do
      person = FactoryBot.create(:person)
      login_as(person)
      project = person.projects.first

      isa_investigation = FactoryBot.create(:investigation, is_isa_json_compliant: true, projects: [project], contributor: person)
      get :edit, params: { id: isa_investigation }
      assert_response :success
      assert_select 'a.btn[href=?]', single_page_path(id: project, item_type: 'investigation', item_id: isa_investigation.id), text: 'Cancel'

      # Failed update re-renders the edit form -> still back to the single page
      put :update, params: { id: isa_investigation.id, investigation: { title: '' } }
      assert_select 'a.btn[href=?]', single_page_path(id: project, item_type: 'investigation', item_id: isa_investigation.id), text: 'Cancel'

      # Non ISA-JSON compliant investigations keep the default cancel path
      investigation = FactoryBot.create(:investigation, is_isa_json_compliant: false, projects: [project], contributor: person)
      get :edit, params: { id: investigation }
      assert_response :success
      assert_select 'a.btn[href=?]', investigation_path(investigation), text: 'Cancel'
    end
  end

  test "shouldn't show edit for unauthorized user" do
    i = FactoryBot.create(:investigation, policy: FactoryBot.create(:private_policy))
    login_as(FactoryBot.create(:user))
    get :edit, params: { id: i }
    assert_redirected_to investigation_path(i)
    assert flash[:error]
  end

  test 'should update' do
    i = investigations(:metabolomics_investigation)
    put :update, params: { id: i.id, investigation: { title: 'test' } }

    assert_redirected_to investigation_path(i)
    assert assigns(:investigation)
    assert_equal 'test', assigns(:investigation).title
  end

  test 'should redirect to single page after updating an ISA-JSON compliant investigation' do
    with_single_page_enabled do
      person = FactoryBot.create(:person)
      login_as(person)
      project = person.projects.first
      investigation = FactoryBot.create(:investigation, is_isa_json_compliant: true, projects: [project], contributor: person)

      put :update, params: { id: investigation.id, investigation: { title: 'new title' } }

      assert_redirected_to single_page_path(id: project, item_type: 'investigation', item_id: investigation.id)
      assert_equal 'new title', investigation.reload.title
    end
  end

  test 'cancel and update stay in the originating project of a multi-project ISA-JSON investigation' do
    with_single_page_enabled do
      person = FactoryBot.create(:person)
      project1 = person.projects.first
      project2 = FactoryBot.create(:project)
      person.add_to_project_and_institution(project2, person.institutions.first)
      login_as(person)
      investigation = FactoryBot.create(:investigation, is_isa_json_compliant: true, projects: [project1, project2], contributor: person)

      get :edit, params: { id: investigation, single_page: project2.id }
      assert_response :success
      assert_select 'a.btn[href=?]', single_page_path(id: project2, item_type: 'investigation', item_id: investigation.id), text: 'Cancel'

      put :update, params: { id: investigation.id, investigation: { title: 'new title' }, single_page: project2.id }
      assert_redirected_to single_page_path(id: project2, item_type: 'investigation', item_id: investigation.id)

      # A project the investigation doesn't belong to is ignored
      other_project = FactoryBot.create(:project)
      put :update, params: { id: investigation.id, investigation: { title: 'newer title' }, single_page: other_project.id }
      assert_redirected_to single_page_path(id: project1, item_type: 'investigation', item_id: investigation.id)
    end
  end

  test 'cancel and update fall back to the investigation page when the single page is unavailable' do
    with_single_page_enabled do
      person = FactoryBot.create(:person)
      login_as(person)
      project = person.projects.first
      investigation = FactoryBot.create(:investigation, is_isa_json_compliant: true, projects: [project], contributor: person)

      %i[project_single_page_enabled isa_json_compliance_enabled].each do |setting|
        with_config_value(setting, false) do
          # single_page param set, so form_submit_buttons' own default would also point at the single page
          get :edit, params: { id: investigation, single_page: project.id }
          assert_response :success
          assert_select 'a.btn[href=?]', investigation_path(investigation), text: 'Cancel'
          assert_select 'a.btn[href*=?]', 'single_pages', count: 0

          put :update, params: { id: investigation.id, investigation: { title: "title without #{setting}" }, single_page: project.id }
          assert_redirected_to investigation_path(investigation)
        end
      end
    end
  end

  test 'should create' do
    login_as(FactoryBot.create :user)
    assert_difference('Investigation.count') do
      put :create, params: { investigation: FactoryBot.attributes_for(:investigation, project_ids: [User.current_user.person.projects.first.id]), sharing: valid_sharing }
    end
    assert assigns(:investigation)
    assert !assigns(:investigation).new_record?
  end

  test 'should create an investigations and associate it with a publication without publication type' do
    user = FactoryBot.create(:user)
    project = user.person.projects.first
    p = FactoryBot.create(:publication)
    p.publication_type_id = nil
    disable_authorization_checks { p.save! }
    login_as(user)
    assert_difference('Investigation.count',1) do
      post :create, params: { investigation: { title: 'investigation with publication', project_ids: [project.id.to_s],publication_ids: [p.id.to_s] } }
    end
    investigation = assigns(:investigation)
    assert_nil p.publication_type_id
    assert p.investigations.include?(investigation)
    assert investigation.publications.include?(p)
  end

  test 'should create with policy' do
    user = FactoryBot.create(:user)
    project = user.person.projects.first
    another_project = FactoryBot.create(:project)
    login_as(user)
    assert_difference('Investigation.count') do
      post :create, params: { investigation: FactoryBot.attributes_for(:investigation, project_ids: [User.current_user.person.projects.first.id]), policy_attributes: { access_type: Policy::ACCESSIBLE,
                                                                                                                                                                        permissions_attributes: project_permissions([project, another_project], Policy::EDITING) } }
    end

    investigation = assigns(:investigation)
    assert investigation
    projects_with_permissions = investigation.policy.permissions.map(&:contributor)
    assert_includes projects_with_permissions, project
    assert_includes projects_with_permissions, another_project
    assert_equal 2, investigation.policy.permissions.count
    assert_equal Policy::EDITING, investigation.policy.permissions[0].access_type
    assert_equal Policy::EDITING, investigation.policy.permissions[1].access_type
  end

  test 'should fall back to form when no title validation fails' do
    login_as(FactoryBot.create :user)

    assert_no_difference('Investigation.count') do
      post :create, params: { investigation: { project_ids: [User.current_user.person.projects.first.id] } }
    end
    assert_template :new

    assert assigns(:investigation)
    assert !assigns(:investigation).valid?
    assert !assigns(:investigation).errors.empty?
  end

  test 'should fall back to form when no projects validation fails' do
    login_as(FactoryBot.create :user)

    assert_no_difference('Investigation.count') do
      post :create, params: { investigation: { title: 'investigation with no projects' } }
    end
    assert_template :new

    assert assigns(:investigation)
    assert !assigns(:investigation).valid?
    assert !assigns(:investigation).errors.empty?
  end

  test 'no edit button in show for unauthorized user' do
    login_as(FactoryBot.create(:user))
    get :show, params: { id: FactoryBot.create(:investigation, policy: FactoryBot.create(:private_policy)) }
    assert_select 'a', text: /Edit #{I18n.t('investigation')}/i, count: 0
  end

  test 'edit button in show for authorized user' do
    get :show, params: { id: investigations(:metabolomics_investigation) }
    assert_select 'a[href=?]', edit_investigation_path(investigations(:metabolomics_investigation)), text: /Edit #{I18n.t('investigation')}/i, count: 1
  end

  test 'no add study button for person that cannot edit' do
    inv = FactoryBot.create(:investigation)
    login_as(FactoryBot.create(:user))

    assert !inv.can_edit?

    get :show, params: { id: inv }
    assert_select 'a', text: /Add a #{I18n.t('study')}/i, count: 0
  end

  test "unauthorized user can't edit investigation" do
    i = FactoryBot.create(:investigation, policy: FactoryBot.create(:private_policy))
    login_as(FactoryBot.create(:user))
    get :edit, params: { id: i }
    assert_redirected_to investigation_path(i)
    assert flash[:error]
  end

  test "unauthorized users can't update investigation" do
    i = FactoryBot.create(:investigation, policy: FactoryBot.create(:private_policy))
    login_as(FactoryBot.create(:user))
    put :update, params: { id: i.id, investigation: { title: 'test' } }

    assert_redirected_to investigation_path(i)
  end

  test 'should destroy investigation' do
    i = FactoryBot.create(:investigation, contributor: User.current_user.person)
    assert_difference('Investigation.count', -1) do
      delete :destroy, params: { id: i.id }
    end
    assert !flash[:error]
    assert_redirected_to investigations_path
  end

  test 'unauthorized user should not destroy investigation' do
    i = FactoryBot.create(:investigation, policy: FactoryBot.create(:private_policy))
    login_as(FactoryBot.create(:user))
    assert_no_difference('Investigation.count') do
      delete :destroy, params: { id: i.id }
    end
    assert flash[:error]
    assert_redirected_to i
  end

  test 'should not destroy investigation with a study' do
    investigation = investigations(:metabolomics_investigation)
    assert_no_difference('Investigation.count') do
      delete :destroy, params: { id: investigation.id }
    end
    assert flash[:error]
    assert_redirected_to investigation
  end

  test 'option to delete investigation without study' do
    get :show, params: { id: FactoryBot.create(:investigation, contributor: User.current_user.person).id }
    assert_select 'a', text: /Delete #{I18n.t('investigation')}/i, count: 1
  end

  test 'no option to delete investigation with study' do
    get :show, params: { id: investigations(:metabolomics_investigation).id }
    assert_select 'a', text: /Delete #{I18n.t('investigation')}/i, count: 0
  end

  test 'no option to delete investigation when unauthorized' do
    i = FactoryBot.create :investigation, policy: FactoryBot.create(:private_policy)
    login_as FactoryBot.create(:user)
    get :show, params: { id: i.id }
    assert_select 'a', text: /Delete #{I18n.t('investigation')}/i, count: 0
  end

  test 'should_add_nofollow_to_links_in_show_page' do
    get :show, params: { id: investigations(:investigation_with_links_in_description) }
    assert_select 'div#description' do
      assert_select 'a[rel="nofollow"]'
    end
  end

  test 'object based on existing one' do
    inv = FactoryBot.create :investigation, title: 'the inv', policy: FactoryBot.create(:public_policy)
    get :new_object_based_on_existing_one, params: { id: inv.id }
    assert_response :success
    assert_select '#investigation_title[value=?]', 'the inv'
  end

  test 'object based on existing one when unauthorised' do
    inv = FactoryBot.create :investigation, title: 'the inv', policy: FactoryBot.create(:private_policy), contributor: FactoryBot.create(:person)
    refute inv.can_view?
    get :new_object_based_on_existing_one, params: { id: inv.id }
    assert_response :forbidden
  end

  test 'new object based on existing one when can view but not logged in' do
    inv = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))
    logout
    assert inv.can_view?
    get :new_object_based_on_existing_one, params: { id: inv.id }
    assert_redirected_to inv
    refute_nil flash[:error]
  end

  test 'filtering by project' do
    project = projects(:sysmo_project)
    get :index, params: { filter: { project: project.id } }
    assert_response :success
  end

  test 'should show the contributor avatar' do
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))
    get :show, params: { id: investigation }
    assert_response :success
    assert_select '.author-list-item' do
      assert_select 'a[href=?]', person_path(investigation.contributing_user.person) do
        assert_select 'img'
      end
    end
  end

  test 'should add creators' do
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))
    creator = FactoryBot.create(:person)
    assert investigation.creators.empty?

    put :update, params: { id: investigation.id, investigation: { title: investigation.title, creator_ids: [creator.id] } }
    assert_redirected_to investigation_path(investigation)

    assert investigation.creators.include?(creator)
  end

  test 'should not have creators association box when editing' do
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))

    get :edit, params: { id: investigation.id }
    assert_response :success
    assert_select '#creators_list', count:0
  end

  test 'should show creators' do
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))
    creator = FactoryBot.create(:person)
    investigation.creators = [creator]
    investigation.save
    investigation.reload
    assert investigation.creators.include?(creator)

    get :show, params: { id: investigation.id }
    assert_response :success
    assert_select 'li.author-list-item a[href=?]', "/people/#{creator.id}"
  end

  test 'should show other creators' do
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))
    other_creators = 'john smith'
    investigation.other_creators = other_creators
    investigation.save
    investigation.reload

    get :show, params: { id: investigation.id }
    assert_response :success
    assert_select '#author-box .additional-credit', text: 'john smith', count: 1
  end

  test 'programme investigations through nested routing' do
    assert_routing 'programmes/2/investigations', controller: 'investigations', action: 'index', programme_id: '2'
    programme = FactoryBot.create(:programme)
    person = FactoryBot.create(:person,project:programme.projects.first)
    investigation = FactoryBot.create(:investigation, projects: programme.projects, policy: FactoryBot.create(:public_policy),contributor:person)
    investigation2 = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))

    get :index, params: { programme_id: programme.id }

    assert_response :success
    assert_select 'div.list_item_title' do
      assert_select 'a[href=?]', investigation_path(investigation), text: investigation.title
      assert_select 'a[href=?]', investigation_path(investigation2), text: investigation2.title, count: 0
    end
  end

  test 'send publish approval request' do
    gatekeeper = FactoryBot.create(:asset_gatekeeper)
    investigation = FactoryBot.create(:investigation, projects: [gatekeeper.projects.first], policy: FactoryBot.create(:private_policy),contributor:FactoryBot.create(:person,project:gatekeeper.projects.first))
    login_as(investigation.contributor)

    refute investigation.can_view?(nil)

    assert_enqueued_emails 1 do
      put :update, params: { investigation: { title: investigation.title }, id: investigation.id, policy_attributes: { access_type: Policy::VISIBLE } }
    end

    refute investigation.can_view?(nil)

    assert_includes ResourcePublishLog.requested_approval_assets_for_gatekeeper(gatekeeper), investigation
  end

  test 'dont send publish approval request if elevating permissions from VISIBLE -> ACCESSIBLE' do # They're the same for ISA things
    gatekeeper = FactoryBot.create(:asset_gatekeeper)
    person = FactoryBot.create(:person,project:gatekeeper.projects.first)
    investigation = FactoryBot.create(:investigation, projects: gatekeeper.projects, contributor:person,
                                      policy: FactoryBot.create(:public_policy, access_type: Policy::VISIBLE))
    login_as(person)

    assert investigation.is_published?

    assert_no_enqueued_emails do
      put :update, params: { investigation: { title: investigation.title }, id: investigation.id, policy_attributes: { access_type: Policy::ACCESSIBLE } }
    end

    assert_empty ResourcePublishLog.requested_approval_assets_for_gatekeeper(gatekeeper)
  end

  test 'can delete an investigation with subscriptions' do
    i = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy, access_type: Policy::VISIBLE))
    p = FactoryBot.create(:person)
    FactoryBot.create(:subscription, person: i.contributor, subscribable: i)
    FactoryBot.create(:subscription, person: p, subscribable: i)

    login_as(i.contributor)

    assert_difference('Subscription.count', -2) do
      assert_difference('Investigation.count', -1) do
        delete :destroy, params: { id: i.id }
      end
    end

    assert_redirected_to investigations_path
  end

  test 'shows how to create snapshot to get a citation' do
    study = FactoryBot.create(:study)
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:publicly_viewable_policy), studies: [study], contributor:study.contributor)
    login_as(investigation.contributor)

    refute investigation.snapshots.any?

    get :show, params: { id: investigation }

    assert_response :success
    assert_select '#citation-instructions a[href=?]', new_investigation_snapshot_path(investigation)
  end

  test 'shows how to publish investigation to get a citation' do
    study = FactoryBot.create(:study)
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:private_policy),
                                      studies: [study], contributor:study.contributor)
    login_as(investigation.contributor)

    refute investigation.permitted_for_research_object?

    get :show, params: { id: investigation }

    assert_response :success
    assert_select '#citation-instructions a[href=?]', check_related_items_investigation_path(investigation)
  end

  test 'shows how to get a citation for a snapshotted investigation' do
    study = FactoryBot.create(:study)
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:publicly_viewable_policy),
                                      studies: [study], contributor:study.contributor, creators: [study.contributor])

    login_as(investigation.contributor)
    investigation.create_snapshot

    assert investigation.permitted_for_research_object?
    assert investigation.snapshots.any?

    get :show, params: { id: investigation }

    assert_response :success
    assert_select '#citation-instructions .alert p', text: /You have created 1 snapshot of this Investigation/
    assert_select '#citation-instructions a[href=?]', '#snapshots'
  end

  test 'does not show how to get a citation if no manage permission' do
    person = FactoryBot.create(:person)
    another_person = FactoryBot.create(:person,project:person.projects.first)
    study = FactoryBot.create(:study,contributor:another_person)
    investigation = FactoryBot.create(:investigation, projects:another_person.projects, contributor:another_person,
                                      policy: FactoryBot.create(:publicly_viewable_policy), studies: [study],
                                      creators: [another_person])

    login_as(person)
    investigation.create_snapshot

    assert investigation.permitted_for_research_object?
    assert investigation.snapshots.any?
    refute investigation.can_manage?(person.user)
    assert investigation.can_view?(person.user)

    get :show, params: { id: investigation }

    assert_response :success
    assert_select '#citation-instructions', count: 0
  end

  test 'manage menu item appears according to permission' do
    check_manage_edit_menu_for_type('investigation')
  end

  test 'can access manage page with manage rights' do
    person = FactoryBot.create(:person)
    investigation = FactoryBot.create(:investigation, contributor:person)
    login_as(person)
    assert investigation.can_manage?
    get :manage, params: { id: investigation }
    assert_response :success

    # check the project form exists, studies and assays don't have this
    assert_select 'div#add_projects_form', count:1

    assert_select 'div#temporary_links', count:1

    assert_select 'div#author-form', count:1
  end

  test 'cannot access manage page with edit rights' do
    person = FactoryBot.create(:person)
    investigation = FactoryBot.create(:investigation, policy:FactoryBot.create(:private_policy, permissions:[FactoryBot.create(:permission, contributor:person, access_type:Policy::EDITING)]))
    login_as(person)
    assert investigation.can_edit?
    refute investigation.can_manage?
    get :manage, params: { id:investigation }
    assert_redirected_to investigation_path(investigation)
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

    investigation = FactoryBot.create(:investigation, contributor:person, projects:[proj1], policy:FactoryBot.create(:private_policy))

    login_as(person)
    assert investigation.can_manage?

    patch :manage_update, params: { id: investigation,
                                    investigation: {
                                      creator_ids: [other_creator.id],
                                      project_ids: [proj1.id, proj2.id]
                                    },
                                    policy_attributes: { access_type: Policy::VISIBLE, permissions_attributes: { '1' => { contributor_type: 'Person', contributor_id: other_person.id, access_type: Policy::MANAGING } }
                                    } }

    assert_redirected_to investigation

    investigation.reload
    assert_equal [proj1,proj2],investigation.projects.sort_by(&:id)
    assert_equal [other_creator],investigation.creators
    assert_equal Policy::VISIBLE,investigation.policy.access_type
    assert_equal 1,investigation.policy.permissions.count
    assert_equal other_person,investigation.policy.permissions.first.contributor
    assert_equal Policy::MANAGING,investigation.policy.permissions.first.access_type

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

    investigation = FactoryBot.create(:investigation, projects:[proj1], policy:FactoryBot.create(:private_policy,
                                                                                                 permissions:[FactoryBot.create(:permission,contributor:person, access_type:Policy::EDITING)]))

    login_as(person)
    refute investigation.can_manage?
    assert investigation.can_edit?

    assert_equal [proj1],investigation.projects
    assert_empty investigation.creators

    patch :manage_update, params: { id: investigation,
                                    investigation: {
                                      creator_ids: [other_creator.id],
                                      project_ids: [proj1.id, proj2.id]
                                    },
                                    policy_attributes: { access_type: Policy::VISIBLE, permissions_attributes: { '1' => { contributor_type: 'Person', contributor_id: other_person.id, access_type: Policy::MANAGING } }
                                    } }

    refute_nil flash[:error]

    investigation.reload
    assert_equal [proj1],investigation.projects
    assert_empty investigation.creators
    assert_equal Policy::PRIVATE,investigation.policy.access_type
    assert_equal 1,investigation.policy.permissions.count
    assert_equal person,investigation.policy.permissions.first.contributor
    assert_equal Policy::EDITING,investigation.policy.permissions.first.access_type

  end



  test 'create an investigation with extended metadata' do
    cmt = FactoryBot.create(:simple_investigation_extended_metadata_type)

    login_as(FactoryBot.create(:person))

    assert_difference('Investigation.count') do
      inv_attributes = FactoryBot.attributes_for(:investigation, project_ids: [User.current_user.person.projects.first.id])
      cm_attributes = {extended_metadata_attributes:{extended_metadata_type_id: cmt.id,
                                                     data:{
                                                       "name":'fred',
                                                       "age":22}}}

      put :create, params: { investigation: inv_attributes.merge(cm_attributes), sharing: valid_sharing }
    end

    assert inv=assigns(:investigation)

    assert cm = inv.extended_metadata

    assert_equal cmt, cm.extended_metadata_type
    assert_equal 'fred',cm.get_attribute_value('name')
    assert_equal 22,cm.get_attribute_value('age')
    assert_nil cm.get_attribute_value('datetime')
  end

  test 'create an investigation with extended metadata validated' do
    cmt = FactoryBot.create(:simple_investigation_extended_metadata_type)

    login_as(FactoryBot.create(:person))

    # invalid age - needs to be a number
    assert_no_difference('Investigation.count') do
      inv_attributes = FactoryBot.attributes_for(:investigation, project_ids: [User.current_user.person.projects.first.id])
      cm_attributes = {extended_metadata_attributes:{extended_metadata_type_id: cmt.id, data:{'name':'fred','age':'not a number'}}}

      put :create, params: { investigation: inv_attributes.merge(cm_attributes), sharing: valid_sharing }
    end

    assert inv=assigns(:investigation)
    refute inv.valid?

    # name is required
    assert_no_difference('Investigation.count') do
      inv_attributes = FactoryBot.attributes_for(:investigation, project_ids: [User.current_user.person.projects.first.id])
      cm_attributes = {extended_metadata_attributes:{extended_metadata_type_id: cmt.id, data:{'name':nil,'age':22}}}

      put :create, params: { investigation: inv_attributes.merge(cm_attributes), sharing: valid_sharing }
    end

    assert inv=assigns(:investigation)
    refute inv.valid?

  end

  test 'show enabled extended metadata types only' do
    emt = FactoryBot.create(:simple_investigation_extended_metadata_type)
    emt2 = FactoryBot.create(:simple_investigation_extended_metadata_type, enabled: false)
    login_as(FactoryBot.create(:person))
    get :new
    assert_response :success
    assert_select 'select#extended_metadata_attributes_extended_metadata_type_id' do
      assert_select 'option[value=?]',emt.id, text:emt.title, count: 1
      assert_select 'option[value=?]',emt2.id, text:emt2.title, count: 0
    end
    emt.update_column(:enabled, false)
    get :new
    assert_response :success
    assert_select 'select#extended_metadata_attributes_extended_metadata_type_id', count: 0

  end

  test 'editing an investigation with disabled extended metadata should show the option' do
    person = FactoryBot.create(:person)
    login_as(person)
    emt = FactoryBot.create(:simple_study_extended_metadata_type)
    investigation = FactoryBot.create(:investigation, extended_metadata: ExtendedMetadata.new(extended_metadata_type: emt, data: { name: 'John', age: 12 }), contributor: person)
    investigation.save!
    investigation.extended_metadata.extended_metadata_type.update_column(:enabled, false)
    refute investigation.extended_metadata.enabled?

    get :edit, params: { id: investigation }
    assert_response :success
    assert_select 'select#extended_metadata_attributes_extended_metadata_type_id' do
      assert_select 'option[value=?]',emt.id, text: "#{emt.title} (DISABLED)", count: 1
    end
  end

  test 'should create with discussion link' do
    person = FactoryBot.create(:person)
    login_as(person)
    assert_difference('AssetLink.discussion.count') do
      assert_difference('Investigation.count') do
        post :create, params: { investigation: { title: 'test7',
                                                 project_ids: [person.projects.first.id],
                                                 discussion_links_attributes: [{ url: "http://www.slack.com/" }] } }
      end
    end
    investigation = assigns(:investigation)
    assert_equal 'http://www.slack.com/', investigation.discussion_links.first.url
    assert_equal AssetLink::DISCUSSION, investigation.discussion_links.first.link_type
  end

  test 'should show discussion link' do
    disc_link = FactoryBot.create(:discussion_link)
    investigation = FactoryBot.create(:investigation, contributor: User.current_user.person)
    investigation.discussion_links = [disc_link]
    get :show, params: { id: investigation }
    assert_response :success
    assert_select 'div.panel-heading', text: /Discussion Channel/, count: 1
  end

  test 'should update node with discussion link' do
    person = FactoryBot.create(:person)
    investigation = FactoryBot.create(:investigation, contributor: person)
    login_as(person)
    assert_nil investigation.discussion_links.first
    assert_difference('AssetLink.discussion.count') do
      assert_difference('ActivityLog.count') do
        put :update, params: { id: investigation.id,
                               investigation: { discussion_links_attributes: [{ url: "http://www.slack.com/" }] } }
      end
    end
    assert_redirected_to investigation_path(assigns(:investigation))
    assert_equal 'http://www.slack.com/', investigation.discussion_links.first.url
  end

  test 'should destroy related assetlink when the discussion link is removed ' do
    person = FactoryBot.create(:person)
    login_as(person)
    asset_link = FactoryBot.create(:discussion_link)
    investigation = FactoryBot.create(:investigation, contributor: person)
    investigation.discussion_links = [asset_link]
    assert_difference('AssetLink.discussion.count', -1) do
      put :update, params: { id: investigation.id, investigation: { discussion_links_attributes:[{ id:asset_link.id, _destroy:'1' }] } }
    end
    assert_redirected_to investigation_path(investigation = assigns(:investigation))
    assert_empty investigation.discussion_links
  end

  test 'investigation needs more than one study for ordering' do
    person = FactoryBot.create(:admin)
    login_as(person)
    investigation = FactoryBot.create(:investigation,
                                      policy: FactoryBot.create(:public_policy),
                                      contributor: person)
    get :show, params: { id: investigation.id }

    assert_response :success
    assert_select 'a[href=?]',
                  order_studies_investigation_path(investigation), count: 0

    investigation.studies += [FactoryBot.create(:study,
                                                policy: FactoryBot.create(:public_policy),
                                                contributor: person)]
    get :show, params: { id: investigation.id }
    assert_response :success
    assert_select 'a[href=?]',
                  order_studies_investigation_path(investigation), count: 0

    investigation.studies +=  [FactoryBot.create(:study,
                                                 policy: FactoryBot.create(:public_policy),
                                                 contributor: person)]
    get :show, params: { id: investigation.id }
    assert_response :success
    assert_select 'a[href=?]',
                  order_studies_investigation_path(investigation), count: 1
  end

  test 'ordering only by editor' do
    person = FactoryBot.create(:admin)
    login_as(person)
    investigation = FactoryBot.create(:investigation,
                                      policy: FactoryBot.create(:all_sysmo_viewable_policy),
                                      contributor: person)
    investigation.studies += [FactoryBot.create(:study,
                                                policy: FactoryBot.create(:public_policy),
                                                contributor: person)]
    investigation.studies += [FactoryBot.create(:study,
                                                policy: FactoryBot.create(:public_policy),
                                                contributor: person)]
    get :show, params: { id: investigation.id }
    assert_response :success
    assert_select 'a[href=?]',
                  order_studies_investigation_path(investigation), count: 1

    login_as(:aaron)
    get :show, params: { id: investigation.id }
    assert_response :success
    assert_select 'a[href=?]',
                  order_studies_investigation_path(investigation), count: 0
  end

  test 'new should include tags element' do
    get :new
    assert_response :success
    assert_select 'div.panel-heading', text: /Tags/, count: 1
    assert_select 'select#tag_list', count: 1
  end

  test 'new should not include tags element when tags disabled' do
    with_config_value :tagging_enabled, false do
      get :new
      assert_response :success
      assert_select 'div.panel-heading', text: /Tags/, count: 0
      assert_select 'select#tag_list', count: 0
    end
  end

  test 'edit should include tags element' do
    inv = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))
    get :edit, params: { id: inv.id }
    assert_response :success

    assert_select 'div.panel-heading', text: /Tags/, count: 1
    assert_select 'select#tag_list', count: 1
  end

  test 'edit should not include tags element when tags disabled' do
    with_config_value :tagging_enabled, false do
      inv = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))
      get :edit, params: { id: inv.id }
      assert_response :success

      assert_select 'div.panel-heading', text: /Tags/, count: 0
      assert_select 'select#tag_list', count: 0
    end
  end

  test 'show should include tags box' do
    inv = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))
    get :show, params: { id: inv.id }
    assert_response :success

    assert_select 'div.panel-heading', text: /Tags/, count: 1
    assert_select 'select#tag_list', count: 1
  end

  test 'show should not include tags box when tags disabled' do
    with_config_value :tagging_enabled, false do
      inv = FactoryBot.create(:investigation, policy: FactoryBot.create(:public_policy))
      get :show, params: { id: inv.id }
      assert_response :success

      assert_select 'div.panel-heading', text: /Tags/, count: 0
      assert_select 'select#tag_list', count: 0
    end
  end

  test 'should add tag on creation' do
    person = FactoryBot.create(:person)
    project = person.person.projects.first
    login_as(person)
    assert_difference('Investigation.count') do
      put :create, params: { investigation: FactoryBot.attributes_for(:investigation, project_ids: [project.id]),
                             tag_list: 'my_tag' }
    end
    assert_equal 'my_tag', assigns(:investigation).tags_as_text_array.first
  end

  test 'should add tag on edit' do
    person = FactoryBot.create(:person)
    inv = FactoryBot.create(:investigation, creator_ids: [person.id])
    login_as(person)
    put :update, params: { id: inv.id, investigation: { title: 'test' }, tag_list: 'my_tag' }
    assert_equal 'my_tag', assigns(:investigation).tags_as_text_array.first
  end

  test 'do not get index if feature disabled' do
    with_config_value(:isa_enabled, false) do
      get :index
      assert_redirected_to root_path
      assert flash[:error].include?('disabled')
    end
  end

  test 'Should not export an isa json with unauthorized studies and assays' do
    with_config_value(:project_single_page_enabled, true) do
      current_user = FactoryBot.create(:user)
      other_user = FactoryBot.create(:user)

      login_as(current_user)
      project = FactoryBot.create(:project)
      current_user.person.add_to_project_and_institution(project, current_user.person.institutions.first)
      other_user.person.add_to_project_and_institution(project, current_user.person.institutions.first)
      investigation = FactoryBot.create(:investigation, projects: [project], contributor: current_user.person, is_isa_json_compliant: true)

      study_sop = FactoryBot.create(:max_sop, projects: [project], contributor: current_user.person, title:'Sample collection protocol')
      assay1_sop = FactoryBot.create(:min_sop, projects: [project], contributor: current_user.person, title: 'Protocol Assay 1')
      assay2_sop = FactoryBot.create(:min_sop, projects: [project], contributor: current_user.person, title: 'Protocol Assay 2')
      sop_sample_attribute_type = FactoryBot.create(:sop_sample_attribute_type)

      source_sample_type = FactoryBot.create(:isa_source_sample_type, template_id: FactoryBot.create(:isa_source_template).id)
      sample_collection_sample_type = FactoryBot.create(:isa_sample_collection_sample_type, linked_sample_type: source_sample_type, template_id: FactoryBot.create(:isa_sample_collection_template).id)
      sample_collection_sample_type.sample_attributes.detect { |sa| sa.isa_tag.isa_protocol? }.tap do |sa_attribute|
        sa_attribute.update_column(:sample_attribute_type_id, sop_sample_attribute_type.id)
      end
      accessible_study = FactoryBot.create(:study,
                                           investigation: investigation,
                                           sample_types:[source_sample_type, sample_collection_sample_type],
                                           contributor: current_user.person,
                                           sops: [study_sop])


      source_sample = FactoryBot.create(:sample,
                                        title: 'source 1',
                                        sample_type: source_sample_type,
                                        project_ids: [project.id],
                                        data: {
                                          'Source Name': 'Source Name',
                                          'Source Characteristic 1': 'Source Characteristic 1',
                                          'Source Characteristic 2':
                                            source_sample_type
                                              .sample_attributes
                                              .find_by_title('Source Characteristic 2')
                                              .sample_controlled_vocab
                                              .sample_controlled_vocab_terms
                                              .first
                                              .label
                                        },
                                        contributor: current_user.person)

      study_sample =
        FactoryBot.create(:sample,
                          title: 'study sample 1',
                          sample_type: sample_collection_sample_type,
                          project_ids: [project.id],
                          data: {
                            Input: [source_sample.id],
                            'sample collection': study_sop.id,
                            'sample collection parameter value 1': 'sample collection parameter value 1',
                            'Sample Name': 'sample name',
                            'sample characteristic 1': 'sample characteristic 1'
                          },
                          contributor: current_user.person)

      hidden_study_sample =
        FactoryBot.create(:sample,
                          title: 'study sample 2',
                          sample_type: sample_collection_sample_type,
                          project_ids: [project.id],
                          data: {
                            Input: [source_sample.id],
                            'sample collection': study_sop.id,
                            'sample collection parameter value 1': 'sample collection parameter value 2',
                            'Sample Name': 'sample name 2',
                            'sample characteristic 1': 'sample characteristic 2'
                          },
                          contributor: other_user.person)

      # Create a 'private' assay in an assay stream
      stream_1 = FactoryBot.create(:assay_stream, title: 'Assay Stream 1', study: accessible_study, contributor: other_user.person)
      assert_equal(stream_1.study, accessible_study)
      assert(stream_1.is_assay_stream?)
      assay_1_stream_1_sample_type = FactoryBot.create(:isa_assay_material_sample_type, contributor: other_user.person, linked_sample_type: sample_collection_sample_type, template_id: FactoryBot.create(:isa_assay_material_template).id)
      assay_1_stream_1_sample_type.sample_attributes.detect { |sa| sa.isa_tag.isa_protocol? }.tap do |sa_attribute|
        sa_attribute.update_column(:sample_attribute_type_id, sop_sample_attribute_type.id)
      end

      assay_1_stream_1 = FactoryBot.create(:assay, position: 1, sample_type: assay_1_stream_1_sample_type, study: accessible_study, contributor: other_user.person, assay_stream_id: stream_1.id, sops: [assay1_sop])
      assay_2_stream_1_sample_type = FactoryBot.create(:isa_assay_data_file_sample_type, contributor: other_user.person, linked_sample_type: assay_1_stream_1_sample_type, template_id: FactoryBot.create(:isa_assay_data_file_template).id)
      assay_2_stream_1_sample_type.sample_attributes.detect { |sa| sa.isa_tag.isa_protocol? }.tap do |sa_attribute|
        sa_attribute.update_column(:sample_attribute_type_id, sop_sample_attribute_type.id)
      end

      assay_2_stream_1 = FactoryBot.create(:assay, position: 2, sample_type: assay_2_stream_1_sample_type, study: accessible_study, contributor: other_user.person, assay_stream_id: stream_1.id, sops: [assay2_sop])

      # Create an assay stream with all assays visible
      stream_2 = FactoryBot.create(:assay_stream, title: 'Assay Stream 2', study: accessible_study, contributor: current_user.person)
      assert_equal(stream_2.study, accessible_study)
      assert(stream_2.is_assay_stream?)
      assay_1_stream_2_sample_type = FactoryBot.create(:isa_assay_material_sample_type, contributor: current_user.person, linked_sample_type: sample_collection_sample_type, template_id: FactoryBot.create(:isa_assay_material_template).id)
      assay_1_stream_2_sample_type.sample_attributes.detect { |sa| sa.isa_tag.isa_protocol? }.tap do |sa_attribute|
        sa_attribute.update_column(:sample_attribute_type_id, sop_sample_attribute_type.id)
      end
      assay_1_stream_2 = FactoryBot.create(:assay, position: 1, sample_type: assay_1_stream_2_sample_type, study: accessible_study, contributor: current_user.person, assay_stream_id: stream_2.id)

      assay_2_stream_2_sample_type = FactoryBot.create(:isa_assay_data_file_sample_type, contributor: current_user.person, linked_sample_type: assay_1_stream_2_sample_type, template_id: FactoryBot.create(:isa_assay_data_file_template).id)
      assay_2_stream_2_sample_type.sample_attributes.detect { |sa| sa.isa_tag.isa_protocol? }.tap do |sa_attribute|
        sa_attribute.update_column(:sample_attribute_type_id, sop_sample_attribute_type.id)
      end
      assay_2_stream_2 = FactoryBot.create(:assay, position: 2, sample_type: assay_2_stream_2_sample_type, study: accessible_study, contributor: current_user.person, assay_stream_id: stream_2.id)

      # create samples in second assay stream with viewing permission

      assay_1_stream_2_sample =
        FactoryBot.create(:sample,
                          title: 'Assay 1 - stream 2 - sample 1',
                          sample_type: assay_1_stream_2_sample_type,
                          project_ids: [project.id],
                          data: {
                            Input: [study_sample.id],
                            'Protocol Assay 1': assay1_sop.id,
                            'Assay 1 parameter value 1': 'Assay 1 parameter value 1',
                            'Assay 1 parameter value 2': assay_1_stream_2_sample_type
                                                           .sample_attributes
                                                           .find_by(title: 'Assay 1 parameter value 2')
                                                           .sample_controlled_vocab
                                                           .sample_controlled_vocab_terms
                                                           .first
                                                           .label,
                            'Assay 1 parameter value 3': assay_1_stream_2_sample_type
                                                           .sample_attributes
                                                           .find_by(title: 'Assay 1 parameter value 3')
                                                           .sample_controlled_vocab
                                                           .sample_controlled_vocab_terms
                                                           .first
                                                           .label,
                            'Extract Name': 'Extract 1 stream 2',
                            'other material characteristic 1': 'other material characteristic 1',
                            'other material characteristic 2': assay_1_stream_2_sample_type
                                                                 .sample_attributes
                                                                 .find_by(title: 'other material characteristic 2')
                                                                 .sample_controlled_vocab
                                                                 .sample_controlled_vocab_terms
                                                                 .first
                                                                 .label,
                            'other material characteristic 3': assay_1_stream_2_sample_type
                                                                 .sample_attributes
                                                                 .find_by(title: 'other material characteristic 3')
                                                                 .sample_controlled_vocab
                                                                 .sample_controlled_vocab_terms
                                                                 .first
                                                                 .label},
                          contributor: current_user.person)

      assay_1_stream_2_hidden_sample =
        FactoryBot.create(:sample,
                          title: 'Assay 1 - stream 2 - sample 2',
                          sample_type: assay_1_stream_2_sample_type,
                          project_ids: [project.id],
                          data: {
                            Input: [study_sample.id],
                            'Protocol Assay 1': assay1_sop.id,
                            'Assay 1 parameter value 1': 'Assay 1 parameter value 1',
                            'Assay 1 parameter value 2': assay_1_stream_2_sample_type
                                                           .sample_attributes
                                                           .find_by(title: 'Assay 1 parameter value 2')
                                                           .sample_controlled_vocab
                                                           .sample_controlled_vocab_terms
                                                           .second
                                                           .label,
                            'Assay 1 parameter value 3': assay_1_stream_2_sample_type
                                                           .sample_attributes
                                                           .find_by(title: 'Assay 1 parameter value 3')
                                                           .sample_controlled_vocab
                                                           .sample_controlled_vocab_terms
                                                           .second
                                                           .label,
                            'Extract Name': 'Extract 1 stream 2',
                            'other material characteristic 1': 'other material characteristic 1',
                            'other material characteristic 2': assay_1_stream_2_sample_type
                                                                 .sample_attributes
                                                                 .find_by(title: 'other material characteristic 2')
                                                                 .sample_controlled_vocab
                                                                 .sample_controlled_vocab_terms
                                                                 .second
                                                                 .label,
                            'other material characteristic 3': assay_1_stream_2_sample_type
                                                                 .sample_attributes
                                                                 .find_by(title: 'other material characteristic 3')
                                                                 .sample_controlled_vocab
                                                                 .sample_controlled_vocab_terms
                                                                 .second
                                                                 .label},
                          contributor: other_user.person)

      assay_2_stream_2_sample =
        FactoryBot.create(:sample,
                          title: 'Assay 2 - stream 2 - sample 1',
                          sample_type: assay_2_stream_2_sample_type,
                          project_ids: [project.id],
                          data: {
                            Input: [assay_1_stream_2_sample.id],
                            'Protocol Assay 2': assay2_sop.id,
                            'Assay 2 parameter value 1': 'Assay 2 parameter value 1',
                            'Assay 2 parameter value 2': assay_2_stream_2_sample_type
                                                           .sample_attributes
                                                           .find_by(title: 'Assay 2 parameter value 2')
                                                           .sample_controlled_vocab
                                                           .sample_controlled_vocab_terms
                                                           .first
                                                           .label,
                            'Assay 2 parameter value 3': assay_2_stream_2_sample_type
                                                           .sample_attributes
                                                           .find_by(title: 'Assay 2 parameter value 3')
                                                           .sample_controlled_vocab
                                                           .sample_controlled_vocab_terms
                                                           .first
                                                           .label,
                            'File Name': 'file 1 stream 2',
                            'Data file comment 1': 'Data file comment 1',
                            'Data file comment 2': assay_2_stream_2_sample_type
                                                     .sample_attributes
                                                     .find_by(title: 'Data file comment 2')
                                                     .sample_controlled_vocab
                                                     .sample_controlled_vocab_terms
                                                     .first
                                                     .label,
                            'Data file comment 3': assay_2_stream_2_sample_type
                                                     .sample_attributes
                                                     .find_by(title: 'Data file comment 3')
                                                     .sample_controlled_vocab
                                                     .sample_controlled_vocab_terms
                                                     .first
                                                     .label},
                          contributor: current_user.person)

      assay_2_stream_2_hidden_sample =
        FactoryBot.create(:sample,
                          title: 'Assay 2 - stream 2 - sample 2',
                          sample_type: assay_2_stream_2_sample_type,
                          project_ids: [project.id],
                          data: {
                            Input: [assay_1_stream_2_sample.id],
                            'Protocol Assay 2': assay2_sop.id,
                            'Assay 2 parameter value 1': 'Assay 2 parameter value 1',
                            'Assay 2 parameter value 2': assay_2_stream_2_sample_type
                                                           .sample_attributes
                                                           .find_by(title: 'Assay 2 parameter value 2')
                                                           .sample_controlled_vocab
                                                           .sample_controlled_vocab_terms
                                                           .second
                                                           .label,
                            'Assay 2 parameter value 3': assay_2_stream_2_sample_type
                                                           .sample_attributes
                                                           .find_by(title: 'Assay 2 parameter value 3')
                                                           .sample_controlled_vocab
                                                           .sample_controlled_vocab_terms
                                                           .second
                                                           .label,
                            'File Name': 'file 1 stream 2',
                            'Data file comment 1': 'Data file comment 1',
                            'Data file comment 2': assay_2_stream_2_sample_type
                                                     .sample_attributes
                                                     .find_by(title: 'Data file comment 2')
                                                     .sample_controlled_vocab
                                                     .sample_controlled_vocab_terms
                                                     .second
                                                     .label,
                            'Data file comment 3': assay_2_stream_2_sample_type
                                                     .sample_attributes
                                                     .find_by(title: 'Data file comment 3')
                                                     .sample_controlled_vocab
                                                     .sample_controlled_vocab_terms
                                                     .second
                                                     .label},
                          contributor: other_user.person)


      get :export_isa, params: { id: investigation.id }

      assert_response :success
      json_investigation = JSON.parse(response.body)
      assert json_investigation['studies'].map { |s| s['title'] }.include? accessible_study.title
      study_json = json_investigation['studies'].first

      # Total assays
      assert_equal accessible_study.assays.count, 6
      # Assay_streams
      assert_equal accessible_study.assay_streams.count, 2
      # Child assays
      assert_equal accessible_study.assay_streams.map(&:child_assays).compact.flatten.count, 4
      # Only one assay should end up in 1 assay stream in the ISA JSON
      assert_equal study_json['assays'].count, 1

      sample_ids = study_json['materials']['samples'].map { |sample| sample['@id'] }

      # Check whether permitted samples end up in the materials
      assert sample_ids.include?("#sample/#{study_sample.id}")
      refute sample_ids.include?("#sample/#{hidden_study_sample.id}")

      # Check whether permitted study samples end up in the study's processSequence
      study_output_ids = []
      study_json['processSequence'].map do |process|
        process['outputs'].map { |output| study_output_ids.push(output['@id']) }
      end

      assert study_output_ids.include? "#sample/#{study_sample.id}"
      refute study_output_ids.include? "#sample/#{hidden_study_sample.id}"

      # Check the protocols at the study level
      protocols_json = study_json['protocols']
      assert_equal protocols_json.length, 3
      sops_with_sop_type_annotations = protocols_json.select { |protocol| !protocol["protocolType"]["termAccession"].blank? }
      assert_equal sops_with_sop_type_annotations.length, 1
      assert_equal study_sop.sop_type_annotations.first, sops_with_sop_type_annotations.first["protocolType"]["termAccession"]
      assert_equal study_sop.sop_type_annotation_values.first.sample_controlled_vocab.source_ontology, sops_with_sop_type_annotations.first["protocolType"]["termSource"]
      assay_json = study_json['assays'].first

      # Check otherMaterials
      other_material_ids = assay_json['materials']['otherMaterials'].map { |om| om['@id'] }
      assert other_material_ids.include? "#other_material/#{assay_1_stream_2_sample.id}"
      refute other_material_ids.include? "#other_material/#{assay_1_stream_2_hidden_sample.id}"

      # Check dataFiles
      data_file_ids = assay_json['dataFiles'].map { |df| df['@id'] }
      assert data_file_ids.include? "#data_file/#{assay_2_stream_2_sample.id}"
      refute data_file_ids.include? "#data_file/#{assay_2_stream_2_hidden_sample.id}"

      # Check whether permitted study samples end up in the assay's processSequence
      assay_output_ids = []
      assay_json['processSequence'].map do |process|
        process['outputs'].map { |output| assay_output_ids.push(output['@id']) }
      end

      assert assay_output_ids.include? "#other_material/#{assay_1_stream_2_sample.id}"
      assert assay_output_ids.include? "#data_file/#{assay_2_stream_2_sample.id}"
      refute assay_output_ids.include? "#other_material/#{assay_1_stream_2_hidden_sample.id}"
      refute assay_output_ids.include? "#data_file/#{assay_2_stream_2_hidden_sample.id}"
    end
  end

  test 'display single page button if feature enabled' do
    with_config_value(:project_single_page_enabled, true) do
      current_user = FactoryBot.create(:user)
      login_as(current_user)
      inv = FactoryBot.create(:investigation, contributor: current_user.person)

      get :show, params: { id: inv }
      assert_response :success

      assert_select 'a', text: 'Single Page', count: 1
    end
  end

  test 'display adjusted buttons if isa json compliant' do
    with_config_value(:isa_json_compliance_enabled, true) do
      current_user = FactoryBot.create(:user)
      login_as(current_user)
      inv = FactoryBot.create(:investigation, is_isa_json_compliant: true, contributor: current_user.person)

      get :show, params: { id: inv }
      assert_response :success

      assert_select 'a', text: /Design #{I18n.t('study')}/i, count: 1
      assert_select 'a', text: 'Export ISA', count: 1

      assert_select 'a', text: /Add a #{I18n.t('study')}/i, count: 0
    end
  end

  test 'compliance to isa json checked if ISA-JSON compliance enabled' do
    current_user = FactoryBot.create(:user)
    login_as(current_user)

    with_config_values({isa_json_compliance_enabled: false, project_single_page_enabled: false}) do
      get :new
      assert_response :success

      assert_select 'input[type="checkbox"][checked="checked"]#investigation_is_isa_json_compliant', count: 0
    end

    with_config_values({isa_json_compliance_enabled: true, project_single_page_enabled: true}) do
      get :new
      assert_response :success

      assert_select 'input[type="checkbox"][checked="checked"]#investigation_is_isa_json_compliant', count: 1
    end
  end

  test 'isa json compliance on edit page' do
    current_user = FactoryBot.create(:user)

    inv = FactoryBot.create(:investigation, contributor: current_user.person)
    isa_json_inv = FactoryBot.create(:investigation, contributor: current_user.person, is_isa_json_compliant: true)

    login_as(current_user)
    with_config_values({isa_json_compliance_enabled: false, project_single_page_enabled: false}) do
      get :edit, params: { id: inv }
      assert_response :success
      assert_select 'input[type="checkbox"][checked="checked"]#investigation_is_isa_json_compliant', count: 0

      get :edit, params: { id: isa_json_inv }
      assert_response :success
      assert_select 'input[type="checkbox"][checked="checked"]#investigation_is_isa_json_compliant', count: 1

    end
  end

  test 'update from fair data menu option' do
    person = FactoryBot.create(:person)
    login_as(person)
    inv = FactoryBot.create(:investigation, external_identifier:'test-inv-identifier', contributor: person)
    inv2 = FactoryBot.create(:investigation, external_identifier:'', contributor: person)
    inv3 = FactoryBot.create(:investigation, external_identifier:'test-inv-identifier2', contributor: FactoryBot.create(:person), policy: FactoryBot.create(:editing_public_policy))
    assert inv.can_manage?
    assert inv2.can_manage?
    refute inv3.can_manage?
    assert inv3.can_view?

    with_config_value(:fair_data_station_enabled, true) do
      get :show, params: { id: inv }
      assert_response :success
      assert_select 'li a[href=?]', update_from_fairdata_station_investigation_path(inv), text:'Update from FAIR Data Station', count: 1

      get :show, params: { id: inv2 }
      assert_response :success
      assert_select 'li a[href=?]', update_from_fairdata_station_investigation_path(inv2), text:'Update from FAIR Data Station', count: 0

      get :show, params: { id: inv3 }
      assert_response :success
      assert_select 'li a[href=?]', update_from_fairdata_station_investigation_path(inv3), text:'Update from FAIR Data Station', count: 0
    end

    with_config_value(:fair_data_station_enabled, false) do
      get :show, params: { id: inv }
      assert_response :success
      assert_select 'li a[href=?]', update_from_fairdata_station_investigation_path(inv), text:'Update from FAIR Data Station', count: 0
    end
  end

  test 'update from fairdata station' do
    person = FactoryBot.create(:person)
    login_as(person)
    inv = FactoryBot.create(:investigation, external_identifier:'test-inv-identifier', contributor: person)
    inv2 = FactoryBot.create(:investigation, external_identifier:'test-inv-identifier2', contributor: FactoryBot.create(:person), policy: FactoryBot.create(:editing_public_policy))
    with_config_value(:fair_data_station_enabled, true) do
      get :update_from_fairdata_station, params: { id: inv }
      assert_response :success

      get :update_from_fairdata_station, params: { id: inv2 }
      assert_redirected_to inv2
      assert_match /You are not authorized to manage this Investigation/, flash[:error]
    end

    with_config_value(:fair_data_station_enabled, false) do
      get :update_from_fairdata_station, params: { id: inv }
      assert_redirected_to :root
      assert_match /Fair data station are disabled/, flash[:error]
    end
  end

  test 'disable fair data station submit if currently in progress' do
    upload = FactoryBot.create(:update_fair_data_station_upload)
    upload.update_task.update_attribute(:status, Task::STATUS_QUEUED)
    login_as(upload.contributor)
    get :update_from_fairdata_station, params: { id: upload.investigation }
    assert_response :success
    assert_select 'input.disabled#datastation_data[type="file"]' do |input|
      assert input.attr('onclick').present?
      assert input.attr('data-tooltip').present?
    end
    assert_select 'input.disabled[type="submit"]' do |input|
      assert input.attr('onclick').present?
      assert input.attr('data-tooltip').present?
    end
    assert_select 'div#fair-data-station-update-status-panel.panel'

    upload.update_task.update_attribute(:status, Task::STATUS_ACTIVE)
    get :update_from_fairdata_station, params: { id: upload.investigation }
    assert_response :success
    assert_select 'input.disabled#datastation_data[type="file"]' do |input|
      assert input.attr('onclick').present?
      assert input.attr('data-tooltip').present?
    end
    assert_select 'input.disabled[type="submit"]' do |input|
      assert input.attr('onclick').present?
      assert input.attr('data-tooltip').present?
    end
    assert_select 'div#fair-data-station-update-status-panel.panel'

    upload.update_task.update_attribute(:status, Task::STATUS_DONE)
    get :update_from_fairdata_station, params: { id: upload.investigation }
    assert_response :success
    assert_select 'input#datastation_data[type="file"]' do |input|
      refute input.attr('onclick').present?
      refute input.attr('data-tooltip').present?
    end
    assert_select 'input[type="submit"]' do |input|
      refute input.attr('onclick').present?
      refute input.attr('data-tooltip').present?
    end
    assert_select 'input.disabled#datastation_data[type="file"]', count: 0
    assert_select 'input.disabled[type="submit"]', count: 0
    assert_select 'div#fair-data-station-update-status-panel.panel'

    upload.update_task.update_attribute(:status, Task::STATUS_FAILED)
    get :update_from_fairdata_station, params: { id: upload.investigation }
    assert_response :success
    assert_select 'input#datastation_data[type="file"]' do |input|
      refute input.attr('onclick').present?
      refute input.attr('data-tooltip').present?
    end
    assert_select 'input[type="submit"]' do |input|
      refute input.attr('onclick').present?
      refute input.attr('data-tooltip').present?
    end
    assert_select 'input.disabled#datastation_data[type="file"]', count: 0
    assert_select 'input.disabled[type="submit"]', count: 0
    assert_select 'div#fair-data-station-update-status-panel.panel'

    upload.update_attribute(:show_status, false)
    get :update_from_fairdata_station, params: { id: upload.investigation }
    assert_response :success
    assert_select 'input#datastation_data[type="file"]' do |input|
      refute input.attr('onclick').present?
      refute input.attr('data-tooltip').present?
    end
    assert_select 'input[type="submit"]' do |input|
      refute input.attr('onclick').present?
      refute input.attr('data-tooltip').present?
    end
    assert_select 'input.disabled#datastation_data[type="file"]', count: 0
    assert_select 'input.disabled[type="submit"]', count: 0
    assert_select 'div#fair-data-station-update-status-panel.panel', count: 0
  end

  test 'submit from fair data station' do
    investigation = setup_test_case_investigation
    login_as(investigation.contributor)
    ttl_file = fixture_file_upload('fair_data_station/seek-fair-data-station-modified-test-case.ttl')

    assert_difference('FairDataStationUpload.count') do
      assert_no_difference('Policy.count') do
        assert_difference('ContentBlob.count') do
          assert_enqueued_jobs(1, only: FairDataStationUpdateJob) do
            post :submit_fairdata_station, params: { id: investigation, datastation_data: ttl_file }
            assert_redirected_to update_from_fairdata_station_investigation_path(investigation)
          end
        end
      end
    end

    fds_upload = FairDataStationUpload.last
    assert fds_upload.update_purpose?
    assert_equal investigation.contributor, fds_upload.contributor
    assert_equal investigation,  fds_upload.investigation
    assert_equal 'seek-test-investigation', fds_upload.investigation_external_identifier
    content_blob = fds_upload.content_blob
    assert_equal 'seek-fair-data-station-modified-test-case.ttl', content_blob.original_filename
    assert_equal 'text/turtle', content_blob.content_type
    assert_equal ttl_file.size, content_blob.file_size
    assert fds_upload.update_task&.pending?
    refute fds_upload.import_task&.pending?
  end

  test 'submit fairdata station no file' do
    investigation = setup_test_case_investigation
    login_as(investigation.contributor)


    assert_no_difference('FairDataStationUpload.count') do
      assert_no_difference('Policy.count') do
        assert_no_difference('ContentBlob.count') do
          assert_no_enqueued_jobs(only: FairDataStationUpdateJob) do
            post :submit_fairdata_station, params: { id: investigation }
            assert_response :unprocessable_entity
            assert_match /No file was submitted/, flash[:error]
            assert_select 'div#error_flash', text: /No file was submitted/
          end
        end
      end
    end
  end

  test 'submit fairdata station invalid file' do
    investigation = setup_test_case_investigation
    login_as(investigation.contributor)
    ttl_file = fixture_file_upload('fair_data_station/empty.ttl')

    assert_no_difference('FairDataStationUpload.count') do
      assert_no_difference('Policy.count') do
        assert_no_difference('ContentBlob.count') do
          assert_no_enqueued_jobs(only: FairDataStationUpdateJob) do
            post :submit_fairdata_station, params: { id: investigation, datastation_data: ttl_file }
            assert_response :unprocessable_entity
            assert_match /Unable to find an Investigation within the file/, flash[:error]
            assert_select 'div#error_flash', text: /Unable to find an Investigation within the file/
          end
        end
      end
    end
  end

  test 'submit from fair data station no permission or disabled' do
    investigation = setup_test_case_investigation
    investigation.update(policy: FactoryBot.create(:editing_public_policy))
    login_as(FactoryBot.create(:person))
    assert investigation.can_edit?
    refute investigation.can_manage?
    ttl_file = fixture_file_upload('fair_data_station/seek-fair-data-station-modified-test-case.ttl')

    assert_no_difference('FairDataStationUpload.count') do
      assert_no_difference('Policy.count') do
        assert_no_difference('ContentBlob.count') do
          assert_no_enqueued_jobs(only: FairDataStationUpdateJob) do
            post :submit_fairdata_station, params: { id: investigation, datastation_data: ttl_file }
            assert_redirected_to investigation
            assert_match /You are not authorized to manage this Investigation/, flash[:error]
          end
        end
      end
    end


    login_as(investigation.contributor)
    assert investigation.can_manage?

    assert_no_difference('FairDataStationUpload.count') do
      assert_no_difference('Policy.count') do
        assert_no_difference('ContentBlob.count') do
          assert_no_enqueued_jobs(only: FairDataStationUpdateJob) do
            with_config_value(:fair_data_station_enabled, false) do
              post :submit_fairdata_station, params: { id: investigation, datastation_data: ttl_file }
              assert_redirected_to :root
              assert_match /Fair data station are disabled/, flash[:error]
            end
          end
        end
      end
    end
  end

  test 'submit from fair data station external id mis match' do
    investigation = setup_test_case_investigation
    investigation.update(external_identifier: 'some-other-id')
    login_as(investigation.contributor)
    ttl_file = fixture_file_upload('fair_data_station/seek-fair-data-station-modified-test-case.ttl')

    assert_no_difference('FairDataStationUpload.count') do
      assert_no_difference('Policy.count') do
        assert_no_difference('ContentBlob.count') do
          assert_no_enqueued_jobs(only: FairDataStationUpdateJob) do
            post :submit_fairdata_station, params: { id: investigation, datastation_data: ttl_file }
            assert_response :unprocessable_entity
            assert_match /Investigation external identifiers do not match/, flash[:error]
            assert_select 'div#error_flash', text: /Investigation external identifiers do not match/
          end
        end
      end
    end
  end

  test 'submit from fair data station already in progress' do
    investigation = setup_test_case_investigation
    upload = FactoryBot.create(:update_fair_data_station_upload, investigation: investigation,
                               investigation_external_identifier: investigation.external_identifier,
                               contributor: investigation.contributor)
    upload.update_task.update_attribute(:status, Task::STATUS_QUEUED)
    login_as(investigation.contributor)
    ttl_file = fixture_file_upload('fair_data_station/seek-fair-data-station-modified-test-case.ttl')

    assert_no_difference('FairDataStationUpload.count') do
      assert_no_difference('Policy.count') do
        assert_no_difference('ContentBlob.count') do
          assert_no_enqueued_jobs(only: FairDataStationUpdateJob) do
            post :submit_fairdata_station, params: { id: investigation, datastation_data: ttl_file }
            assert_response :unprocessable_entity
            assert_match /An existing update of this Investigation is currently already in progress/, flash[:error]
            assert_select 'div#error_flash', text: /An existing update of this Investigation is currently already in progress/
          end
        end
      end
    end

  end

  test 'fair_data_station_update_status' do
    upload = FactoryBot.create(:update_fair_data_station_upload)
    upload_other_investigation = FactoryBot.create(:update_fair_data_station_upload, contributor: upload.contributor)
    refute_equal upload.investigation, upload_other_investigation.investigation
    assert_equal upload.contributor, upload_other_investigation.contributor
    upload.update_task.update_attribute(:status, Task::STATUS_QUEUED)
    upload_other_investigation.update_task.update_attribute(:status, Task::STATUS_QUEUED)

    login_as(upload.contributor)

    get :fair_data_station_update_status, params: {id: upload.investigation, upload_id: upload.id}
    assert_response :success
    assert_select "div#fair-data-station-update-#{upload.id}" do
      assert_select 'div.alert-info', text:/Queued/
    end

    # wrong investigation
    get :fair_data_station_update_status, params: {id: upload.investigation, upload_id: upload_other_investigation.id}
    assert_response :forbidden
    assert_empty @response.body

    # different person
    other_person = FactoryBot.create(:person)
    upload.update_column(:contributor_id, other_person.id)
    get :fair_data_station_update_status, params: {id: upload.investigation, upload_id: upload.id}
    assert_response :forbidden
    assert_empty @response.body
    upload.update_column(:contributor_id, upload.contributor.id)

    # invalid id
    get :fair_data_station_update_status, params: {id: upload.investigation, upload_id: FairDataStationUpload.last.id + 1}
    assert_response :forbidden
    assert_empty @response.body

    # no permission
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:editing_public_policy))
    assert investigation.can_edit?
    refute investigation.can_manage?
    get :fair_data_station_update_status, params: {id: investigation, upload_id: upload.id}
    assert_redirected_to investigation_path(investigation)
    assert_equal 'You are not authorized to manage this Investigation.', flash[:error]
  end

  test 'hide_fair_data_station_update_status' do
    upload = FactoryBot.create(:update_fair_data_station_upload)
    upload.update_task.update_attribute(:status, Task::STATUS_DONE)
    person = upload.contributor
    investigation = upload.investigation
    assert upload.show_status?
    login_as(person)
    post :hide_fair_data_station_update_status, params: {id: investigation, upload_id: upload.id}
    assert_response :success
    upload.reload
    refute upload.show_status?
  end

  test 'hide_fair_data_station_update_status not the owner' do
    upload = FactoryBot.create(:update_fair_data_station_upload)
    upload.update_task.update_attribute(:status, Task::STATUS_DONE)
    investigation = upload.investigation
    another_person = FactoryBot.create(:person)
    investigation.policy.permissions.create(access_type: Policy::MANAGING, contributor: another_person)
    assert upload.show_status?
    login_as(another_person)
    assert investigation.can_manage?
    post :hide_fair_data_station_update_status, params: {id: investigation, upload_id: upload.id}
    assert_response :forbidden
    upload.reload
    assert upload.show_status?
  end

  test 'hide_fair_data_station_update_status wrong purpose' do
    upload = FactoryBot.create(:fair_data_station_upload)
    upload.update_task.update_attribute(:status, Task::STATUS_DONE)
    person = upload.contributor
    investigation = FactoryBot.create(:investigation, contributor:person, projects:[upload.project])
    upload.investigation = investigation
    upload.save!
    assert upload.import_purpose?
    assert upload.show_status?
    login_as(person)
    post :fair_data_station_update_status, params: {id: investigation, upload_id: upload.id}
    assert_response :forbidden
    upload.reload
    assert upload.show_status?
  end

  test 'hide_fair_data_station_update_status not finished' do
    upload = FactoryBot.create(:update_fair_data_station_upload)
    upload.update_task.update_attribute(:status, Task::STATUS_ACTIVE)
    person = upload.contributor
    investigation = upload.investigation
    assert upload.show_status?
    login_as(person)
    post :hide_fair_data_station_update_status, params: {id: investigation, upload_id: upload.id}
    assert_response :forbidden
    upload.reload
    assert upload.show_status?
  end

  test 'can show and edit with deleted contributor' do
    investigation = FactoryBot.create(:investigation, deleted_contributor:'Person:99', policy: FactoryBot.create(:public_policy))
    investigation.update_column(:contributor_id, nil)
    assert investigation.can_view?
    assert investigation.can_edit?
    assert_nil investigation.contributor
    get :show, params: { id: investigation.id }
    assert_response :success
    get :edit, params: { id: investigation.id }
    assert_response :success
  end

  test 'can\'t export isa json if not authenticated' do
    with_config_value(:project_single_page_enabled, true) do
      logout
      person = FactoryBot.create(:person)
      project = person.projects.first

      investigation = FactoryBot.create(:investigation, is_isa_json_compliant: true, contributor: person, projects: [project])
      FactoryBot.create(:isa_json_compliant_study, investigation: investigation, contributor: person)

      get :export_isa, params: { id: investigation.id }
      assert_redirected_to investigation_path(investigation)
      assert_equal flash[:error], "You are not authorized to download this Investigation, you may need to login first."

      login_as person
      get :export_isa, params: { id: investigation.id }
      assert_response :ok
    end
  end

  test 'can\'t export isatab json if not authenticated' do
    logout
    person = FactoryBot.create(:person)
    project = person.projects.first

    investigation = FactoryBot.create(:investigation, is_isa_json_compliant: true, contributor: person, projects: [project])
    study = FactoryBot.create(:isa_json_compliant_study, investigation: investigation, contributor: person)
    FactoryBot.create(:complete_assay_stream, study: study, contributor: person, sample_collection_sample_type: study.sample_types.second)

    get :export_isatab_json, params: { id: investigation.id }
    assert_redirected_to investigation_path(investigation)
    assert_equal flash[:error], "You are not authorized to download this Investigation, you may need to login first."

    login_as person
    get :export_isatab_json, params: { id: investigation.id }
    assert_response :ok
  end

  private

  def setup_test_case_investigation
    FactoryBot.create(:fairdata_test_case_investigation_extended_metadata)
    FactoryBot.create(:fairdata_test_case_study_extended_metadata)
    FactoryBot.create(:fairdata_test_case_obsv_unit_extended_metadata)
    FactoryBot.create(:fairdata_test_case_assay_extended_metadata)
    FactoryBot.create(:fairdatastation_test_case_sample_type)
    FactoryBot.create(:experimental_assay_class)

    contributor = FactoryBot.create(:person)
    project = contributor.projects.first
    policy = FactoryBot.create(:public_policy)
    path = "#{Rails.root}/test/fixtures/files/fair_data_station/seek-fair-data-station-test-case.ttl"
    inv = Seek::FairDataStation::Reader.new.parse_graph(path).first
    investigation = Seek::FairDataStation::Writer.new.construct_isa(inv, contributor, [project], policy)
    assert_difference('Investigation.count', 1) do
      investigation.save!
    end
    assert_equal 'seek-test-investigation', investigation.external_identifier
    investigation
  end

  # Tests for temporary link (special auth code) functionality

  test 'should create temporary link for investigation' do
    investigation = FactoryBot.create(:investigation, contributor: User.current_user.person)

    assert_difference('SpecialAuthCode.count', 1) do
      post :manage_update, params: {
        id: investigation.id,
        investigation: {
          title: investigation.title,
          special_auth_codes_attributes: {
            '0' => {
              code: SecureRandom.base64(30),
              expiration_date: (Date.today + 7.days).to_s,
              _destroy: '0'
            }
          }
        }
      }
    end

    assert_redirected_to investigation_path(investigation)

    investigation.reload
    assert_equal 1, investigation.special_auth_codes.count

    code = investigation.special_auth_codes.first
    assert_not_nil code.code
    assert_equal 40, code.code.length
    assert code.expiration_date > Date.today
  end

  test 'should update existing temporary link for investigation' do
    investigation = FactoryBot.create(:investigation, contributor: User.current_user.person)

    # Create initial code
    initial_code = nil
    disable_authorization_checks do
      initial_code = SpecialAuthCode.create!(
        asset: investigation,
        code: SecureRandom.base64(30),
        expiration_date: Date.today + 7.days
      )
    end

    new_expiration = Date.today + 14.days

    assert_no_difference('SpecialAuthCode.count') do
      post :manage_update, params: {
        id: investigation.id,
        investigation: {
          title: investigation.title,
          special_auth_codes_attributes: {
            '0' => {
              id: initial_code.id,
              code: initial_code.code,
              expiration_date: new_expiration.to_s,
              _destroy: '0'
            }
          }
        }
      }
    end

    initial_code.reload
    assert_equal new_expiration, initial_code.expiration_date
  end

  test 'should revoke temporary link for investigation' do
    investigation = FactoryBot.create(:investigation, contributor: User.current_user.person)

    code = nil
    disable_authorization_checks do
      code = SpecialAuthCode.create!(
        asset: investigation,
        code: SecureRandom.base64(30),
        expiration_date: Date.today + 7.days
      )
    end

    assert_difference('SpecialAuthCode.count', -1) do
      post :manage_update, params: {
        id: investigation.id,
        investigation: {
          title: investigation.title,
          special_auth_codes_attributes: {
            '0' => {
              id: code.id,
              _destroy: '1'
            }
          }
        }
      }
    end

    investigation.reload
    assert_equal 0, investigation.special_auth_codes.count
  end

  test 'temporary link persists across page loads' do
    investigation = FactoryBot.create(:investigation, contributor: User.current_user.person)

    # Create code
    post :manage_update, params: {
      id: investigation.id,
      investigation: {
        title: investigation.title,
        special_auth_codes_attributes: {
          '0' => {
            code: SecureRandom.base64(30),
            expiration_date: (Date.today + 7.days).to_s,
            _destroy: '0'
          }
        }
      }
    }

    # Load manage page again
    get :manage, params: { id: investigation.id }
    assert_response :success

    # Verify code still exists in database
    investigation.reload
    assert_equal 1, investigation.special_auth_codes.count
  end

  test 'temporary link code is saved to database with correct attributes' do
    investigation = FactoryBot.create(:investigation, contributor: User.current_user.person)

    expiration_date = Date.today + 10.days

    post :manage_update, params: {
      id: investigation.id,
      investigation: {
        title: investigation.title,
        special_auth_codes_attributes: {
          '0' => {
            code: SecureRandom.base64(30),
            expiration_date: expiration_date.to_s,
            _destroy: '0'
          }
        }
      }
    }

    # Query database directly
    code = SpecialAuthCode.where(
      asset_type: 'Investigation',
      asset_id: investigation.id
    ).first

    assert_not_nil code
    assert_equal 'Investigation', code.asset_type
    assert_equal investigation.id, code.asset_id
    assert_equal expiration_date, code.expiration_date
    assert_equal 40, code.code.length
  end


  test 'investigation accessible with valid code' do
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:private_policy), contributor: User.current_user.person)

    auth_code = nil
    disable_authorization_checks do
      auth_code = SpecialAuthCode.create!(
        asset: investigation,
        code: SecureRandom.base64(30),
        expiration_date: Date.today + 7.days
      )
    end

    logout

    get :show, params: { id: investigation.id, code: auth_code.code }
    assert_response :success
    assert_select 'h1', text: investigation.title
  end

  test 'investigation not accessible with invalid code' do
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:private_policy), contributor: User.current_user.person)

    logout

    get :show, params: { id: investigation.id, code: 'invalid_code' }
    assert_response :forbidden
  end

  test 'investigation not accessible with expired code' do
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:private_policy), contributor: User.current_user.person)

    expired_code = nil
    disable_authorization_checks do
      expired_code = SpecialAuthCode.create!(
        asset: investigation,
        code: SecureRandom.base64(30),
        expiration_date: Date.yesterday
      )
    end

    logout

    get :show, params: { id: investigation.id, code: expired_code.code }
    assert_response :forbidden
  end

  test 'child study not accessible with investigation code - no upward propagation' do
    investigation = FactoryBot.create(:investigation, policy: FactoryBot.create(:private_policy), contributor: User.current_user.person)
    study = FactoryBot.create(:study, investigation: investigation, policy: FactoryBot.create(:private_policy), contributor: User.current_user.person)

    study_code = nil
    disable_authorization_checks do
      study_code = SpecialAuthCode.create!(
        asset: study,
        code: SecureRandom.base64(30),
        expiration_date: Date.today + 7.days
      )
    end

    logout

    # Try to access investigation with study code - should fail
    get :show, params: { id: investigation.id, code: study_code.code }
    assert_response :forbidden
  end

end
