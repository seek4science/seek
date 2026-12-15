# Plan: registering workflow runs

Branch: `wrroc-mc-hack`, from `schema-knowledge-graph-messing` at `8360b8b105`. Written on 2026-12-09.

## 1. Summary

A **WorkflowRun** is a new resource that records one execution of a Workflow. It is registered by uploading a
[Workflow Run RO-Crate](https://www.researchobject.org/workflow-run-crate/) (WRROC), and optionally linked to an
existing Workflow and one of its versions. The crate's metadata goes into the knowledge graph, in the same way a workflow's
RO-Crate does on this branch (`Workflow#ro_crate_metadata` and the `Workflow,ro_crate_metadata,nil,j` row in
`lib/seek/rdf/rdf_mappings.csv`). For background on that work, see [`schema-kg-work.md`](schema-kg-work.md).

### Decisions

- **A full asset without versions.** It uses `acts_as_asset`, so it has projects, a sharing policy, creators and a
  content blob holding the crate. A run records something that happened, so it is immutable and has no explicit
  versions. `Collection` and `Placeholder` are existing assets without versions.
- **Optionally linked to a workflow and a version.** A run can be registered without a workflow, for example when the
  workflow isn't registered in SEEK. If one is chosen, the version defaults to the latest.
- **Included in the first iteration:**
  - the web upload form and show page, with the run's details read from the crate;
  - the JSON API, for create and show, as an optional last step;
  - Solr search and filters;
  - RDF from the crate's metadata.
- **No Schema.org description for now.** The run has no Bioschemas decorator and isn't added to
  `Seek::BioSchema::Serializer::SUPPORTED_TYPES`.

### Out of scope for now

- A Schema.org description of the run, and showing runs in the workflow's own JSON-LD.
- Versions of a run.
- Strict validation against the WRROC profiles. The `conformsTo` profile is recorded, not required.
- Matching the crate's workflow to a SEEK workflow automatically.
- Crates that include their input and output files. For now, a crate is assumed to only reference its files by
  URL, and those are registered as DataFiles. See [section 11](#11-registering-the-runs-files-as-datafiles).
- Links to assays (ISA), and DOIs.

## 2. Data model

### Migration

- **`workflow_runs`:**
  - the usual asset columns, as on `documents` in `db/schema.rb`: `title`, `description`, `contributor_id`,
    `policy_id`, `uuid`, `first_letter`, `license`, `other_creators`, `deleted_contributor`, `doi` and timestamps;
  - `workflow_id` and `workflow_version` (an integer, the version number);
  - `started_at`, `ended_at` and `action_status`, copied from the crate when the run is created, for listings and
    filters;
  - indexes on `contributor_id`, `policy_id` and `workflow_id`.
- **`projects_workflow_runs`.**
- **`workflow_run_auth_lookup`**, with the same shape as `document_auth_lookup`.

No `workflow_run_versions` table is needed.

### Model, `app/models/workflow_run.rb`

```ruby
class WorkflowRun < ApplicationRecord
  acts_as_asset
  include Seek::Rdf::RdfGeneration

  has_one :content_blob, as: :asset, dependent: :destroy
  belongs_to :workflow

  validates :workflow, presence: true
  validate :workflow_version_exists
  validate :crate_is_a_run_crate, on: :create

  has_filter :workflow, :action_status
end
```

- **`workflow_version_object`** returns the `Workflow::Version` for `workflow_version`, and the validation checks
  that it exists.
- **Viewing the workflow:** registering a run against a workflow needs the user to be able to view the workflow. A private
  workflow's runs are not otherwise restricted. Their own policy decides who sees them.

### Workflow

- **Association:** add `has_many :workflow_runs` to `app/models/workflow.rb`, alongside the associations at lines
  24-29.
- **Deleting a workflow:** its runs stop it being deleted, through `state_allows_delete?`, in the same way as an
  Assay with linked samples. The alternative was to destroy the runs with the workflow.

## 3. Reading the crate

### Extractor

Add a new `Seek::WorkflowRunExtractor` in `lib/seek/workflow_run_extractor.rb`.

- **Opening the crate:** it reads only `ro-crate-metadata.json` from the zip, using rubyzip, and parses the
  `@graph` itself. It doesn't unpack the crate with `ROCrate::Reader.read_zip`, as
  `Seek::WorkflowExtractors::ROCrate#open_crate` does, because a run crate can hold large files, and nothing from the
  crate is stored as a workflow. The metadata file closest to the top of the zip is used, as the crate may be within
  a directory. It reads from a file path, an IO, or a `ContentBlob`, including one that hasn't been saved yet.
- **What it reads:**
  - the root dataset's `name`, `description`, `license` and `conformsTo`;
  - each `CreateAction`'s `instrument` (the workflow it ran), `startTime`, `endTime`, `actionStatus`, `agent`,
    `object` (the inputs) and `result` (the outputs);
  - for each input and output, its name, `@type`, the `FormalParameter` it is an example of (`exampleOfWork`), its
    `value` (for a `PropertyValue`), `contentSize`, `encodingFormat`, and the URL of a file;
  - for a Provenance Run Crate, the step `CreateAction`s, so they can be counted and listed later. They are not shown
    in the first iteration.
- **Files are referenced, not included:** for now, a crate is assumed to reference its input and output files by
  URL, as their `@id`, `contentUrl` or `url`, rather than including them. A file's URL is the first of these that is
  an `http` or `https` URL.
- **The main action:** the action whose `instrument` is the crate's `mainEntity`. If there is no `mainEntity`, it is
  the first `CreateAction`.

### Validation

A crate is rejected with a validation error on the upload form, or a 422 from the API, when:

- it isn't a zip;
- it has no RO-Crate metadata file, or the file isn't valid JSON or has no `@graph`;
- it has no `CreateAction`.

A crate without a WRROC profile in `conformsTo` is accepted.

### When a run is created

- **Title, description and license:** if left blank, they default from the crate. The title is the run's name (the
  main action's name), or else the root dataset's name.
- **License from the form:** the license selector always gives a license, the default one if it isn't changed, so it
  is never blank. The form has a "Use the RO-Crate's license, if it has one" option, ticked by default
  (`use_crate_license`). When it is ticked, the crate's license replaces the one chosen, unless the crate has none.
- **Stored columns:** `started_at`, `ended_at` and `action_status` are stored from the main action. The status is
  stored without the Schema.org namespace, for example `CompletedActionStatus`.
- **Only on create:** the crate can't be replaced, so it is only checked and read when the run is created.
- **Read when the page is shown:** the inputs, outputs and agent are read from the crate, and cached against the
  content blob. The run never changes, so the cache never needs expiring.

## 4. Controller, routes and views

### Controller

`WorkflowRunsController` is modelled on `DocumentsController`:

- it includes `Seek::IndexPager`, `Seek::AssetsCommon`, `Seek::AssetsStandardControllerActions` and
  `Seek::Publishing::PublishingCommon`;
- it calls `before_action :workflow_runs_enabled?` and `api_actions :index, :show, :create, :destroy`;
- `update` changes the metadata only. The crate can't be replaced, and there is no `create_version`.

### Upload

Registering a run is one step. It doesn't use the separate metadata page that workflows have
(`WorkflowsController#create_from_ro_crate`, line 101).

The form has:

- the workflow and version, preselected when reached from a workflow's "Register run" button;
- the crate file;
- an optional title and description;
- projects, sharing and creators.

The content blob is built from the upload, as in `Legacy::WorkflowSupport`
(`app/controllers/concerns/legacy/workflow_support.rb`, line 79). Workflows now store crates in a git version, but
an immutable run only needs a stored `ContentBlob`.

### Routes

```ruby
resources :workflow_runs, concerns: [:has_content_blobs, :publishable, :asset]
```

Add a nested `resources :workflow_runs, only: [:index]` under workflows, projects, programmes and people in
`config/routes.rb`.

### Show page

- the workflow and version, with links to them;
- the status, start and end times, duration and agent (a person or software, by name and `@id`);
- tables of inputs and outputs, giving each one's name, `@type`, and value or file, with its size where given;
- the profile the crate conforms to;
- a download link for the crate.

### On the workflow's page

- **Related items:** runs appear in the related items tab once `'WorkflowRun'` is in `RELATABLE_TYPES`
  (`lib/seek/related_items.rb`, line 5). `Seek::RelatedItems` finds them through `Workflow#workflow_runs`.
- **"Register run" button:** add `[WorkflowRun, 'workflow_run[workflow_id]']` to the `'Workflow'` entry in
  `lib/seek/add_buttons.rb` (line 50).

### Search and filters

Search comes from `acts_as_asset` (`lib/seek/acts_as_asset/searching.rb`). A run also indexes:

- its workflow's title, only when the workflow is public, so that a search can't find runs by the title of a
  workflow the searcher can't see;
- from the crate: the agent's name, the crate's workflow name, any error, and the names, parameters, URLs and text
  values of the inputs and outputs (`WorkflowRun#run_search_terms`).

So a run can be found by what it ran and what it used. A run isn't reindexed when its workflow's title or sharing
changes, so a workflow made private can still be found through its runs (see [`next-steps.md`](next-steps.md)).

The filters, alongside the default asset filters (`app/models/concerns/has_filters.rb`), are:

- **workflow:** a workflow the user can't see is labelled as a hidden item, not by its title;
- **status:** labelled Completed, Failed, Running or Planned (`WorkflowRun::ACTION_STATUSES`);
- **started at:** a date filter, like the created and updated filters.

## 5. Registering a new type

`Document` is the template.

### Feature flag

`workflow_runs_enabled`, in:

- `lib/seek/config_setting_attributes.yml`;
- `config/initializers/seek_configuration.rb` (default `true`, as workflows are now enabled by default);
- `config/initializers/seek_testing.rb`;
- `lib/seek/enabled_features_filter.rb` (`FEATURES`), which generates `workflow_runs_enabled?`;
- `AdminController` and `app/views/admin/features_enabled.html.erb`, under Workflows.

Runs need workflows, so they are only enabled when `workflows_enabled` is too.

### Navigation and display

- the navbar create and browse menus (`app/views/layouts/navbar/_create_menu.html.erb` and `_browse_menu.html.erb`);
- `config/locales/en.yml`: the name and the "info" text;
- an avatar in `app/assets/images/avatars/`;
- `ASSET_ORDER` in `config/initializers/seek_main.rb` (line 22);
- `lib/seek/stats/activity_stats.rb`;
- `app/views/admin/pagination.html.erb`.

### API

- `WorkflowRunSerializer`, a `ContributedResourceSerializer`;
- a `workflow_runs` method in `app/serializers/base_serializer.rb`, and `has_many :workflow_runs` in the workflow,
  project, programme and person serializers;
- the OpenAPI definitions (`public/api/definitions/`), descriptions and examples, then regenerate the resolved
  `openapi-v3-resolved` files.

### Tests that list the types

Update the expected type lists in `test/unit/util_test.rb`, and check the internationalization, index table column,
filterer and dashboard stats tests.

## 6. JSON API (optional)

This is the last step, and optional: runs can be registered and used through the web pages without it.

- **`POST /workflow_runs`:** multipart. The `ro_crate` part is the crate. The `data` part is the usual JSON:API
  document, giving the workflow (as a relationship), the `workflow_version`, projects and policy, and optionally the
  title and description. `WorkflowsController#handle_ro_crate_api_post` (`app/controllers/workflows_controller.rb`,
  line 358) is the model to follow. This is how workflow engines and tools would register runs.
- **`GET /workflow_runs/:id`:** returns the metadata, the workflow relationship, `workflow_version`, `started_at`,
  `ended_at`, `action_status`, and the content blob.
- **`GET /workflow_runs` and `DELETE /workflow_runs/:id`:** the standard behaviour.
- **Tests:** `test/integration/api/workflow_run_api_test.rb`, using `ReadApiTestSuite`, with `min_workflow_run` and
  `max_workflow_run` factories. It also tests creating a run from a fixture crate, and that a bad crate gives a 422.

## 7. RDF and the knowledge graph

> **Status: done** in step 4 (`9fe163de26`), with the project links and example queries added in `d6bf121f19`.

### The mapping

A row in `lib/seek/rdf/rdf_mappings.csv`:

```csv
WorkflowRun,ro_crate_metadata,nil,j,,
```

`WorkflowRun#ro_crate_metadata` returns the uploaded crate's `ro-crate-metadata.json`, with two changes:

- an added `@base` of `<run url>/crate/`, in the same way as `Workflow#ro_crate_metadata`. Relative `@id`s such as
  `#run-1` or `outputs/result.txt` become `<run url>/crate/#run-1` and so on, so they are unique to the run.
  Absolute `@id`s, such as an ORCID, a profile IRI or a file's URL, are shared with other items, which the per-item
  named graphs already handle;
- an added entity for the run itself, with the [linking statements](#linking-the-run-into-the-graph).

The method has the same name as the workflow's, to match its mapping row. Both return a JSON-LD string, while
`Project#ro_crate_metadata` and `Person#ro_crate_metadata` return Hash fragments, so the naming clash in
[problem 6](schema-kg-work.md#6-minor-the-csv-mapping-is-now-vestigial) now covers both. A rename should do both
together.

Unlike a workflow, the crate is read as uploaded and never regenerated, so it is cheap to produce. Only its metadata
file is read from the zip.

### RDF capable types

`Seek::Util.rdf_capable_types` (`lib/seek/util.rb`, line 66) only includes the Schema.org supported types. Widen it
to the classes that include `RdfGeneration` and either support Schema.org or describe themselves with an RO-Crate:

```ruby
def self.rdf_capable_types
  cache('rdf_capable_types') do
    persistent_classes.select do |c|
      c.include?(Seek::Rdf::RdfGeneration) && (c.schema_org_supported? || c.rdf_from_ro_crate?)
    end.sort_by(&:name)
  end
end
```

`rdf_from_ro_crate?` is a class method that is `false` by default (`lib/seek/rdf/rdf_generation.rb`) and `true`
for WorkflowRun. Everything that follows from this list then covers runs:

- `rdf_supported?`;
- `.rdf` responses and FAIR Signposting;
- `RdfGenerationQueue` and "regenerate all RDF".

### The `*,to_schema_ld` row

This row would call `to_schema_ld` on a run, which raises `UnsupportedTypeException`. The row now calls a method
that returns `nil` when `schema_org_supported?` is false:

```csv
*,schema_org_json_ld_for_rdf,nil,j,,
```

This also deals with `Git::Version`, mentioned in problem 6.

### Linking the run into the graph

Without Schema.org, no statement in the crate has the run's own IRI as its subject. The crate's statements would be
disconnected from the run, as a workflow's crate is ([problem 5](schema-kg-work.md#5-major-workflow-ro-crate-generation-is-heavy-and-unguarded)).

These statements are added to the RDF copy of the crate only. Every IRI in them is a SEEK URL, the same IRI SEEK
uses as the item's `@id` and as its subject in the graph (`rdf_resource`, which is the item's `polymorphic_url`):

```turtle
<https://seek.example.org/workflow_runs/5>
    schema:subjectOf  <https://seek.example.org/workflow_runs/5/crate/> ;
    schema:producer   <https://seek.example.org/projects/2> ;
    schema:instrument <https://seek.example.org/workflows/12> ,
                      <https://seek.example.org/workflows/12?version=3> .
```

The predicates are given as full IRIs, so they don't depend on the crate's context.

- **`schema:subjectOf <run url>/crate/`** links the run to the crate's root entity. The crate's `./` resolves to
  this IRI through the `@base` added by `ro_crate_metadata`.
- **`schema:producer <project url>`**, for each of the run's projects. It is the predicate other assets use for
  their projects in their Schema.org descriptions. Projects are always public, so this isn't limited.
- **`schema:instrument <workflow url>`** links the run to the workflow. `instrument` is the term WRROC uses on the
  `CreateAction` for the workflow that was run. The crate's own `instrument` points to the crate's copy of the
  workflow, under `<run url>/crate/`, not to SEEK's, so this statement is the only link to SEEK's workflow. It uses
  the workflow's IRI without a version, because that is the subject of the workflow's own statements, so queries
  can join runs to workflows directly.
- **`schema:instrument <workflow url>?version=n`** records which version was run. It is the form SEEK already uses
  for a version's IRI (`resource_url` in `lib/seek/bio_schema/resource_decorators/base_decorator.rb`, and
  `handle_uri_for_item` in `CSVMappingsHandling`). For now nothing in the graph has a version IRI as its subject, as
  a workflow's statements describe its latest version under the unversioned IRI. It becomes useful if versions get
  their own statements later. The alternative is a literal, `<run> schema:version 3`, which says less.

The workflow is optional, and the two `instrument` statements are only added when the run has a workflow and that
workflow is public, as with the related items in the Schema.org descriptions. A private workflow's IRI isn't
published in the graph.

`schema:isBasedOn` is not used, as a workflow's JSON-LD already uses it for the previous version
(`previous_version_url` in `lib/seek/bio_schema/resource_decorators/creative_work.rb`).

These use Schema.org terms but are not a Schema.org description of the run. Without them, the run's statements can
only be found through the crate's root entity, and nothing links the run to SEEK's workflow.

### The WRROC context

Run crates use `https://w3id.org/ro/terms/workflow-run/context` alongside the RO-Crate context. It is in
`Seek::Rdf::JSONLdContexts::CONTEXTS` (`lib/seek/rdf/json_ld_contexts.rb`), with the context file
`lib/seek/rdf/json_ld_contexts/workflow-run.jsonld`, so RDF generation never fetches it. It was copied from that
URL; it maps 16 terms into `https://w3id.org/ro/terms/workflow-run#`.

The [ro-terms repository](https://github.com/ResearchObject/ro-terms) it comes from has no licence file, so the
licence of the context file is unclear. It should be confirmed with its maintainers before release.

Any other remote context a crate names would still be fetched. An option is to reject crates whose contexts aren't
preloaded, or to drop those contexts and log a warning.

### Bioschemas IRIs in run crates

Run crates are stored as uploaded, and most use the RO-Crate 1.1 context. It maps the Bioschemas terms to IRIs
directly under `https://bioschemas.org/`, for example `https://bioschemas.org/ComputationalWorkflow` and
`https://bioschemas.org/ComputationalWorkflow#input`. SEEK's own output, and the RO-Crates it generates for
workflows, use `https://bioschemas.org/terms/`. So the crate's copy of the workflow, and its formal parameters,
don't match the types of SEEK's workflows in queries. The [linking
statements](#linking-the-run-into-the-graph) avoid relying on this, as they point at SEEK's workflow directly.

Workflow crates had the same mismatch, fixed by adding the Bioschemas terms to the crate's context when SEEK
regenerates it. Run crates aren't regenerated, so a fix would rewrite their context in the RDF copy only.

### Errors

The crate parsing in `ro_crate_metadata` is wrapped, so a crate that can't be read is logged and gives no
statements, rather than failing `RdfGenerationJob`. The same is still to do for workflows (problem 5).

### Privacy

A run crate can contain local file paths, host names, parameter values and names of people. It goes into the
public graph only when the run is public, following the graph selection in `RdfRepository`. The upload form should
say that the crate's contents are published with the run.

### Example queries

In `config/sparql_queries.yml`, each with a test in `test/integration/sparql_queries_test.rb`:

- **List workflow runs** (`schema_workflow_runs`): each run, with the workflow and version that was run, its status,
  and when it started and ended.
- **List workflow runs with their workflows and projects** (`schema_workflow_runs_by_project`).
- **List the inputs and outputs of workflow runs** (`schema_workflow_run_inputs_outputs`): the files and folders,
  with their URLs, and the parameter values. A file's URL is its `contentUrl` or `url`, otherwise its own IRI,
  unless that is inside the crate.
- **List all Workflow Run RO-Crates** (`schema_workflow_run_crates`): crates that conform to a Process, Workflow or
  Provenance Run Crate profile, with the run they describe, their main workflow and their profiles. This doesn't
  depend on the linking statements, so it would also find run crates from elsewhere.

## 8. Test fixtures

Add these to `test/fixtures/files/workflow_runs/`:

- `workflow-run.crate.zip`: a Workflow Run Crate of a completed run;
- `provenance-run.crate.zip`: a Provenance Run Crate of a failed run with two steps, within a directory of the zip;
- `not-a-crate.zip`: a zip that isn't an RO-Crate;
- `no-action.crate.zip`: a crate with no `CreateAction`;
- `invalid-json.crate.zip`: a crate whose metadata isn't valid JSON.

These were written for SEEK rather than taken from the WRROC examples, so there is no licence to check. Their input
and output files are referenced by `https://example.com/data/` URLs, and not included.

Added later, as fuller examples:

- `nextflow-workflow.crate.zip` and `nextflow-run.crate.zip`: a Nextflow pipeline, and a Provenance Run Crate of a run
  of it, with input files referenced by URL, output files and folders in the crate, and its steps. See
  [`example-run-crate.md`](example-run-crate.md).
- `kevins-example.crate.zip`: a real run of a Nextflow pipeline on Seqera Platform, with only its metadata file.

## 9. Open questions

- Are the linking statements in [section 7](#linking-the-run-into-the-graph) acceptable while runs have no
  Schema.org description? They now also include `schema:producer` for the run's projects.
- What is the licence of the WRROC context file ([section 7](#the-wrroc-context))?
- Should the Bioschemas IRIs of uploaded run crates be rewritten to SEEK's in the RDF ([section
  7](#bioschemas-iris-in-run-crates))?
- Should the run page name other versions of the WRROC profiles? It names the 0.5 profiles; crates from other tools
  may declare earlier versions, such as 0.1.
- When a run's file is already registered as a DataFile, should it be matched by URL alone, or also by checksum?
  It is matched by URL alone.
- Is the `schema:sameAs` link from a DataFile to its file's URL acceptable, alongside the other linking statements?
- Should a workflow's own JSON-LD list its runs, for example as `subjectOf`?
- Should crates naming contexts that aren't preloaded be rejected?

## 10. Implementation steps

Each step is reviewed before the next. Steps 1 to 8 are done.

1. **Model:** the migration, model, factories, feature flag and type registration (section 5). Unit tests.
   Done in `a4d9a821b7`.
2. **Crate reading:** the extractor and validation, with the fixtures. Unit tests. Done in `dd9e544709`.
3. **Web UI:** the controller, routes, upload form, show page, the "Register run" button and related items.
   Functional tests. Done in `97ef214001`.
4. **RDF:** done in `9fe163de26`.
   - the mapping row and `ro_crate_metadata`;
   - the `rdf_capable_types` change and the `to_schema_ld` guard;
   - the WRROC context;
   - the linking statements and error handling;
   - unit and triple store tests, and the example query.
5. **Docs:** update [`schema-kg-work.md`](schema-kg-work.md) and [`next-steps.md`](next-steps.md). Done.
6. **Search and filters.** Done.
7. **DataFiles:** register the run's input and output files as DataFiles ([section
   11](#11-registering-the-runs-files-as-datafiles)). Unit and functional tests. Done.
8. **Docs:** update [`schema-kg-work.md`](schema-kg-work.md) and [`next-steps.md`](next-steps.md) again, for
   search and the DataFiles. Done.
9. **JSON API (optional):** the serializer, API actions and OpenAPI docs ([section 6](#6-json-api-optional)).
   Integration tests, and a note in the docs.

## 11. Registering the run's files as DataFiles

> **Status: done** in step 7.

When a run is registered, each of its input and output files, whether the crate references it by URL or holds it, is
registered as a DataFile, and linked to the run. The DataFiles the run registered are deleted with it.

### Which files

- Each `File` in the main action's `object` (inputs) and `result` (outputs) with an `http` or `https` URL, or that is
  in the crate's zip, as read by the extractor's `inputs` and `outputs` (`WorkflowRun#registrable_files`). A file is
  in the crate if its `@id` is a relative path, with no `..` taking it outside the crate, and the zip has a file at
  that path.
- **Folders:** a `Dataset` input or output is a folder. It isn't registered itself, but the files it lists in
  `hasPart` are, with the folder's parameter, as are those in folders within it, up to three levels deep. On the run's
  page, a folder is linked to its URL if it has one, and the files and folders in it are listed below it, indented.
- `PropertyValue`s and other values that aren't files aren't registered. They are shown on the run's page. A
  parameter value that happens to be a URL, such as a path given to the workflow as a string, isn't a file either.
- A file with neither a URL nor a file in the zip isn't registered.

### The DataFiles

- **Content of a file referenced by URL:** a `ContentBlob` with the file's URL, the crate's `encodingFormat` as its
  content type, and the last part of the URL's path as its filename. It is treated like any DataFile registered by
  URL: SEEK asks the URL for its size when the blob is saved, and caches small files if remote files are cached
  (`cache_remote_files`).
- **Content of a file in the crate:** a `ContentBlob` holding a copy of the file, read out of the zip
  (`WorkflowRunExtractor#read_crate_file`, up to 100 MB), with the last part of its path as its filename. The
  file is stored twice, in the crate and in the DataFile.
- **Metadata:** the file's name from the crate as the title. The description names the run, and the parameter, for
  example `Input of the workflow run "…", for its input_file parameter.` The run's projects and contributor are used,
  and a copy of its sharing policy, with copies of its permissions (`Policy#deep_copy`). The files are shared as the
  run is when they are registered, and each can be shared differently afterwards.
- **Files already registered:** a DataFile the contributor can view whose content has the same URL is linked
  instead of registering a new one (`WorkflowRun#data_file_for_url`). Two runs of the same data, by people who can
  see each other's DataFiles, share them. A file in the crate is always registered anew, as it is the run's own.
- **Failures:** a file that can't be registered is logged and left out, and the others are still registered.

### Linking runs to DataFiles

- **A join table**, `workflow_run_data_files` (`WorkflowRunDataFile`), with `workflow_run_id`, `data_file_id`,
  `direction` (`input` or `output`), `parameter` (the `FormalParameter`'s name, if the crate gives one),
  `registered` (whether the run registered the DataFile, rather than linking one that existed) and `crate_file` (the
  `@id` of the file in the crate, for a file in the crate).
- **Associations:** `WorkflowRun#data_files`, `#input_data_files` and `#output_data_files`, and
  `DataFile#workflow_runs`. Runs and DataFiles appear in each other's related items, with index pages nested under
  each other.
- **On the run's page:** the inputs and outputs tables have a column for each file's DataFile: a link, "Hidden item"
  if the user can't see it, "Being registered" while the job is queued or running, or "Not registered".
- **In the knowledge graph:** a DataFile's IRI is its SEEK URL, but the crate uses the file's own URL, or for a file
  in the crate, its IRI under `<run url>/crate/`. The run's RDF copy says `<data file> schema:sameAs <file>` for each
  of its public DataFiles, so the two can be joined.

### Deleting a run

The DataFiles a run registered (`registered` in the join table) are deleted with it, by the user deleting the run.
Some are kept:

- a DataFile that existed already, and was only linked to the run;
- one another run is also linked to, as two runs of the same data can share a DataFile;
- one the user can't delete, for example because its sharing has been changed since, or because it is now in an
  assay (`DataFile#can_delete?`).

A DataFile kept because another run shares it isn't deleted when that run is deleted either, as that run didn't
register it.

### When it happens

Registering the files is done after the run is created, by `WorkflowRunDataFilesJob`, a task job, so a crate with
many files doesn't slow the upload. The task's status is shown on the run's page. When it finishes, the run's RDF is
regenerated, to add the `sameAs` links. Registering again, for example if the job is run twice, adds nothing new.
