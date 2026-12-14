# Next steps for the Schema.org knowledge graph branch

Branch: `schema-knowledge-graph-messing`. It contains all of `main`. `seek-1.19` (up to `4cae59d46a`) has been
merged into it on the `schema-kg-merge-seek-1.19` branch (`6a9f086165`). This doc covers:

1. The fixes on this branch that are still worth taking to `seek-1.19`.
2. A plan to bring the branch into `main` for the next release.
3. How SEEK could produce the JERM RDF, the Schema.org/RO-Crate RDF, or both, chosen through the CSV
   mappings file.

For the background and the problems found so far, see [`schema-kg-work.md`](schema-kg-work.md). For the plan to
register workflow runs from Workflow Run RO-Crates, see [`workflow-runs.md`](workflow-runs.md).

## 1. Fixes for `seek-1.19`

Most of the fixes this section used to recommend are now on `seek-1.19`, rewritten there, and came back to this
branch when `seek-1.19` was merged (`6a9f086165`, on `schema-kg-merge-seek-1.19`). See
[Merge of `seek-1.19`](schema-kg-work.md#merge-of-seek-119) for how the conflicts were resolved.

### Already on `seek-1.19`

| Commit here | What | On `seek-1.19` |
|---|---|---|
| `8957927262` | Show every statement of a DESCRIBE or CONSTRUCT query's results | `4c373dcd4a`, `251cfabf26` (#2802) |
| `8023616731` | Give the SPARQL results table a column for each query variable, in order | `707b3d64c4` (#2802) |
| `f232da9be1`, `77902a547e` | Tell IRIs, blank nodes and literals apart in the SPARQL results | `51ef5bf45d`, `a6ce03e090` (#2802) |
| `cb48668857` | Show the full value of a truncated link in the SPARQL results as a tooltip | `95ebabd242`, `e0b7141b7e` (#2802) |
| `51b8c76ef9` | Regenerate the person's and project's RDF when a project membership changes | `e5d16e8619` and others (#2802), which also regenerate the programme's |
| `0718d33736` | Name the Redis container started by the scripts | `143d7ec0e8` (#2791), as `seek-redis-cache` |
| `ee0f533f70` (one line of it) | A workflow version's diagram URL uses the workflow's id | `430e18bc22` (#2803) |
| `bb9f93a956`, `277366b6fc` | Store each item's RDF in its own named graph, sent in single update requests | `08b3f14d38` and others (#2831), with an index graph |
| — | A workflow's plain-text creators have a broken link in its RO-Crate | `81e207a60d`, `4d79ba5af0` (#2824) |

### Still worth taking

| Commit | What | Why it applies to 1.19 |
|---|---|---|
| `bca1417578` | Submit SPARQL queries with GET | Going back in the browser re-submits the form. GET also makes a query's results bookmarkable. Small route and view change. `seek-1.19` still only routes POST. |
| `3c6198999b` | Run RDF jobs on their own queue, with a single one-thread worker | Since the move to Solid Queue, RDF jobs share a queue with other work. Removing an item's statements depends on what the other item graphs hold, so concurrent updates can remove a statement another item has just added. Small config and job change. |
| `9e35220638`, `d05641cfb0` (in part) | Admin button to regenerate all RDF, clearing the store first | `seek-1.19` stores RDF in item graphs, so a store filled before upgrading has to be cleared and regenerated, and it has no way to do that. Take the button, its route, `RdfRegenerateAllJob`, `RdfGenerationQueue.enqueue_all` and the rake task change, and `RdfRepository#clear_all` and `#item_graph_uris`, which this branch now builds on `seek-1.19`'s index graph. Leave out the RO-Crate regeneration settings. |

How to take the regenerate all RDF button:

- **Separate RDF queue:** take `3c6198999b` at the same time. Regenerating everything queues a lot of jobs,
  and a one-thread worker stops them updating the store at the same time. The job clears the store before
  queueing, which is also only safe with one worker.
- **Tests:** take `rdf_regenerate_all_job_test.rb` and the `clear all` triple store test, which don't depend on
  the vocabulary.
- **Check the regenerate list.** On 1.19 the types to regenerate come from `Seek::Util.rdf_capable_types`, which
  there is `JERMVocab.defined_types`. Check that every type in it generates RDF, so the job doesn't queue items
  that do nothing. On this branch that happened with AssetsCreator.
- **Release notes:** say that the triple store needs clearing and regenerating once after upgrading.

### Not for 1.19

- **Everything that changes what RDF is produced:** the Schema.org CSV rows, the ROR enrichment, the
  Publication decorator, Event and Presentation RDF, and the `rdf_capable_types` change.
- **`751807293b`** (regenerate RDF when annotations change): the JERM mappings have no rows for tags
  or controlled vocabulary annotations. Its `delete_all` → `destroy_all` change now runs the
  callbacks of annotations being removed, which is a change in behaviour for a point release.
- **`334aeadc5c` and `e17fc6283c`** (the example queries): they replace the JERM example queries,
  which 1.19 still needs.
- **Config defaults** (`cd7b338bc2`, `7da01532a4`, `01751845b4`): workflows and git enabled by
  default, and the Virtuoso ports. These aren't fixes.

## 2. Bringing the branch into `main`

This branch replaces JERM with Schema.org. The CSV file is reduced to three JSON-LD rows and
`mbox_sha1sum`. `to_rdf_graph` has the JERM steps commented out (`describe_type`,
`additional_triples`, `extended_metadata_triples`, `sample_metadata_triples`). The tests were
converted to Schema.org, or changed to expect no RDF for the ISA types. Merging it as it is would
remove the JERM RDF for every existing installation, and with it the RDF for Investigation, Study,
Assay, ObservationUnit, Model, Strain and CultureGrowthType, which have no Schema.org description.

The plan is to merge in stages. The changes that don't depend on the vocabulary go first. The
vocabulary is then chosen by configuration, as described in section 3.

### Stage 1: infrastructure that doesn't depend on the vocabulary (can go to `main` now)

These work with either vocabulary and can be reviewed as separate PRs. The named graphs, the SPARQL
results fixes and the membership regeneration are already on `seek-1.19`, so reach `main` by merging it. The
regenerate all RDF button and the RDF queue reach `main` the same way if they are taken to `seek-1.19` (see
section 1), or as their own PR if not.

- **When RDF is regenerated:** after annotation changes (`751807293b`), which matters once Schema.org is
  used. Membership changes are on `seek-1.19`.
- **Generating from JSON-LD:**
  - the CSV `j` kind (statements from a JSON-LD method);
  - `jsonld_statements`, with relative IRIs resolved against the item's URL (`741dd2c675`);
  - `http://schema.org/` normalised to `https://` (`7cc0a73c1f`);
  - the RO-Crate contexts preloaded (`c30d00ab4a`).

  On their own these don't change any output.
- **SPARQL UI:**
  - GET submission, unless it goes to `seek-1.19`;
  - the examples panel and dropdown, keeping the JERM queries for now.

  The DESCRIBE fix, the columns per variable, the IRI/literal display and the tooltips are on `seek-1.19`.
- **Schema.org JSON-LD improvements:** these are useful on the page and in data dumps even without
  the knowledge graph:
  - the Publication decorator (`b0d7986a6f`);
  - workflow topics, disciplines and operations (`1edcf0aa88`);
  - the workflow diagram fix for RDF generation (`ee0f533f70`; the diagram URL fix is on `seek-1.19`).

### Stage 2: choose the vocabulary through the CSV mappings (see section 3)

- Restore `main`'s 80 JERM rows, tagged `jerm`. Tag this branch's rows `schema`.
- Bring the steps that aren't in the CSV into it as rows (`describe_type`, `additional_triples`,
  extended metadata, sample attributes, RightField), so that `to_rdf_graph` is driven entirely by the
  CSV.
- Add the `rdf_profiles` setting. Derive `rdf_capable_types` from the active profiles.
- **Default:** `jerm` for the next release, so existing installations see no change. `schema` and
  `jerm,schema` are opt-in from the admin page, followed by "regenerate all RDF".

### Stage 3: tests

- **Before converting:** the JERM tests on `main` (each type's `to_rdf`, the `rdf_test_cases`, the
  triple store tests, FAIR signposting) were converted on this branch. Bring back `main`'s versions
  to run under `jerm`, and keep this branch's versions to run under `schema`.
- **Test helper:** add a `with_rdf_profiles('schema') { ... }` helper, in the same style as
  `with_config_value`, and use it in the Schema.org tests.
- **Profile-independent tests:** run the RDF repository tests (named graphs, single update requests,
  visibility changes) under both profiles, or against a fixed graph.
- **Skipped tests:** un-skip the extended metadata and sample attribute tests under `jerm`. Under
  `schema` they stay skipped until extended metadata becomes `additionalProperty` in the JSON-LD.

### Stage 4: example queries, docs and release

- **Example queries:** tag each query in `config/sparql_queries.yml` with its profile. Show only the
  queries for the active profiles.
- **Upgrade:** add a note to the upgrade instructions saying that changing `rdf_profiles` needs
  "regenerate all RDF". Optionally, add a `seek:upgrade` step that queues this when the setting
  changes.
- **Docs:** document the profiles, the CSV columns, and how a site can add or override rows.

### Still to do before Schema.org can be the default

- **Decorators for the ISA types:**
  - Investigation, Study and Assay as `Dataset` (or ISA-specific JSON-LD);
  - Model as `SoftwareSourceCode` or `Dataset`;
  - ObservationUnit;
  - Strain as `Taxon`, or a `BioChemEntity`.

  Until these exist, `jerm,schema` is the only setting that describes everything.
- **Extended metadata and sample attributes as `additionalProperty`/`PropertyValue`** in the
  JSON-LD. Samples already do this. Doing it for extended metadata would make it visible on the page
  as well.
- **Regenerate a collection's RDF when its items change.** Adding or removing a `CollectionItem`
  only touches the collection (`belongs_to :collection, touch: true`), so its only change is
  `updated_at`, and `queue_rdf_generation` skips it. The same happens when items are changed through
  the collection's `items_attributes`. So the collection's `schema:hasPart`, and the added or removed
  item's `schema:isPartOf`, go stale until something else changes them. Queue the collection and the
  item from `CollectionItem` after commit, in the same way as `GroupMembership` and `Annotation`, with
  `refresh_dependents: false`. This only matters for Schema.org: collections have no JERM RDF.
- **Wrap RO-Crate generation in error handling,** and consider caching each frozen version's crate.
- **Rename `Workflow#ro_crate_metadata` and `WorkflowRun#ro_crate_metadata`** together (for example to
  `ro_crate_metadata_jsonld`), along with their mapping rows. They return a JSON-LD string, but
  `Project#ro_crate_metadata` and `Person#ro_crate_metadata` return Hash fragments.
- **Remove leftovers:**
  - the commented-out code in `to_rdf_graph`;
  - the debugging `pp person.to_rdf` in `rdf_triple_store_test.rb`;
  - the `Test is missing assertions` warning from `test_send_schema_to_store`.

### Workflow runs

Workflow runs are on the `wrroc-mc-hack` branch, built on this one (see [`workflow-runs.md`](workflow-runs.md) and
[Workflow runs](schema-kg-work.md#workflow-runs) in `schema-kg-work.md`). Their RDF only comes from their crate, so
they belong with the Schema.org profile. Before they go to `main`:

- **The JSON API** is the plan's only remaining step, and optional.
- **Run the full test suites.** Only the tests touching runs, RDF, SPARQL and DataFiles have been run on the branch.
- **Confirm the licence of the Workflow Run RO-Crate terms context** in `lib/seek/rdf/json_ld_contexts/`. The
  repository it comes from has no licence file.
- **Decide on the Bioschemas IRIs in uploaded run crates.** They use the RO-Crate 1.1 context's IRIs, directly under
  `https://bioschemas.org/`, rather than SEEK's `https://bioschemas.org/terms/`. They could be rewritten in the RDF
  copy.
- **With profiles:** a run has no JERM RDF, so with only `jerm` active it should not be RDF capable. Its
  `rdf_from_ro_crate?` should then depend on the `schema` profile being active. The `schema:sameAs` links from a
  run's DataFiles belong with the `schema` profile too.
- **Reindex and regenerate runs when their workflow's title or sharing changes.** This is a privacy problem, not
  only stale data. A run's search index has its workflow's title, and its RDF has `schema:instrument` links to the
  workflow, both only while the workflow is public. They are refreshed only when the run itself changes. So when a
  public workflow is made private, its title can still be found by searching for its runs, and the triple store
  still says which runs used it. The reverse also happens: a workflow made public later can't be found through its
  runs. Workflow's dependent items and reindexers should include its runs, so that a change to the workflow's title
  or policy queues reindexing and RDF regeneration of each run.
- **Decide whether the run's files should be fetched.** They are treated like any DataFile registered by URL: SEEK
  asks for each file's size, and caches small files if remote files are cached.

## 3. JERM, Schema.org, or both, through the CSV mappings

### The mapping file today

`lib/seek/rdf/rdf_mappings.csv` is read by `Seek::Rdf::CSVMappingsHandling`. Each row is
`class, method, property, kind, transformation, collection transformation`, where the kind is:

- `u`: a URI;
- `l`: a literal;
- `j` (added on this branch): the method returns JSON-LD, and every statement in it is added.

The `j` kind already makes the CSV a general way to plug in a source of statements. What's missing
is a way to choose which rows apply, and to move the remaining hard-coded steps into the CSV.

### Proposed changes

**1. Add a `profile` column as the first column.** Its values are `jerm`, `schema`, or `*` for rows
that apply to every profile.

```csv
profile,class,method,property,kind,transformation,collection transformation
jerm,*,title,RDF::Vocab::DC.title,l,,
jerm,*,creators,JERMVocab.hasCreator,u,item.class.name=='User' ? item.person : item,
jerm,Assay,assay_type_uri,JERMVocab.hasType,u,,
jerm,*,rdf_type_statements,nil,g,,
jerm,*,additional_triples,nil,g,,
jerm,*,extended_metadata_statements,nil,g,,
jerm,Sample,sample_metadata_statements,nil,g,,
jerm,DataFile,rightfield_statements,nil,g,,
schema,*,schema_org_json_ld_for_rdf,nil,j,,
schema,Workflow,ro_crate_metadata_jsonld,nil,j,,
schema,WorkflowRun,ro_crate_metadata_jsonld,nil,j,,
schema,Institution,ror_json_ld,nil,j,,
*,Person,mbox_sha1sum,RDF::Vocab::FOAF.mbox_sha1sum,l,,
```

Separate files per profile (`rdf_mappings_jerm.csv`, `rdf_mappings_schema.csv`) would also work, and
would make it simpler for a site to override one of them. A column keeps everything in one place and
makes rows shared by both profiles explicit. Either way, the loader only needs to filter the rows.

**2. Add a `g` kind (graph)** for a method that returns an `RDF::Graph` or an array of statements.
`describe_type`, `additional_triples`, `extended_metadata_triples`, `sample_metadata_triples` and the
RightField RDF would become methods returning statements, listed in the CSV, rather than called from
`to_rdf_graph`. `to_rdf_graph` then becomes:

```ruby
def to_rdf_graph
  generate_from_csv_definitions(RDF::Graph.new)
end
```

**3. Add a `rdf_profiles` setting.** It goes in `config_setting_attributes.yml`, with a default of
`['jerm']`, and is shown on the admin page. `generate_from_csv_definitions` would skip rows whose
profile isn't active, and the parsed rows should be cached rather than re-reading the file for every
item.

**4. Derive `rdf_capable_types` from the active profiles:**

- **`jerm`:** `Seek::Rdf::JERMVocab.defined_types.keys`, which is how `main` defines it.
- **`schema`:** the Schema.org supported types that include `RdfGeneration`, which is how this
  branch defines it.
- **Both:** the union of the two.

`rdf_supported?`, the `.rdf` responses, FAIR signposting, "regenerate all", and the filter in
`generate_triples_for_csv_row` that drops related items without RDF all follow from this list, so
they adjust automatically. The guard on this branch that stops items without RDF from being queued
does too.

### How each setting behaves

| | `jerm` | `schema` | `jerm,schema` |
|---|---|---|---|
| Output | As on `main` today | As on this branch | Both sets of triples on the same item IRIs |
| Types with RDF | JERM types, including ISA, Model and Strain | Schema.org types, including Event, Presentation, Institution and Collection, but no ISA types | All of them |
| Example queries | JERM | Schema.org | Both |
| Size of the store | Baseline | Similar | About double for types in both |

### Things to check when running both

- **Same subjects:** both vocabularies describe the same item IRIs, so they combine cleanly in one
  graph. An item gets two `rdf:type`s (for example `jerm:Data` and `schema:Dataset`), which is valid
  and useful for queries in either vocabulary.
- **Duplicate descriptions of related items:** the Schema.org JSON-LD includes short descriptions of
  related items (`@type` and `name`). These overlap with those items' own statements, which is
  harmless because RDF graphs are sets. The per-item named graphs already deal with a statement that
  several items share: removal takes out only what no other item graph holds (#2831).
- **Linking between the vocabularies:** JERM rows link to related items with `u` rows, but only to
  types that are RDF-capable. With both profiles, JERM rows would start linking to Schema.org-only
  types, such as Event, Presentation and Institution. That is probably desirable, but it changes the
  JERM output for sites that turn on `schema`.
- **Changing the setting:** the item graphs record what each item contributed, so "regenerate all"
  replaces everything cleanly. The admin page should say that regeneration is needed when the setting
  changes.
- **Namespaces:** keep `https://schema.org/` as the namespace (already normalised). The JERM rows
  keep using `dcterms`, `foaf`, `sioc` and `jerm`, so the two vocabularies don't share predicates.

### Order of implementation

1. Add the `profile` column and the `g` kind, and tag every current row `schema`. No change in
   behaviour.
2. Turn the four hard-coded steps into `g` methods, and restore `main`'s JERM rows tagged `jerm`.
3. Add the `rdf_profiles` setting and the profile-based `rdf_capable_types`. Make the default `jerm`.
4. Bring back `main`'s JERM tests under `jerm`, and run the Schema.org tests under
   `with_rdf_profiles('schema')`. Add one test of `jerm,schema` that checks both kinds of type
   statement are present and that removing an item leaves nothing behind.
5. Tag the example queries with their profile, and show only those for the active profiles.
