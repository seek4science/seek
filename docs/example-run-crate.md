# The example Nextflow Workflow Run Crate

This describes `test/fixtures/files/workflow_runs/nextflow-run.crate.zip`, a made-up run of a made-up Nextflow
pipeline. It shows how the crate meets the Workflow Run RO-Crate (WRROC) profiles, and how SEEK reads it when it is
registered as a workflow run (see [`workflow-runs.md`](workflow-runs.md)).

Its workflow is also in `nextflow-workflow.crate.zip`, a Workflow RO-Crate of the same pipeline, with the same files
and parameter ids, for registering as a SEEK Workflow.

## The run

`example-org/fastq-qc` 1.2.0 is a DSL2 Nextflow pipeline that checks paired-end FASTQ reads:

1. **FASTQC** reports on the quality of each FASTQ file, with FastQC 0.12.1.
2. **FASTP** trims each sample's pair of reads, with fastp 0.23.4.
3. **MULTIQC** summarises both in one report, with MultiQC 1.25.

The crate records one run of it, by Alex Example on 1 December 2026, from 10:00:00 to 10:08:45 UTC. It completed. It
was run with Nextflow 24.10.0 and this command:

```
nextflow run example-org/fastq-qc -r 1.2.0 -profile docker --input samplesheet.csv --min_quality 25 --adapter CTGTCTCTTATACACATCT
```

The people, the organisation and the `example-org` and `data.example.org` addresses are all made up.

## What's in the zip

| Path | What it is |
| --- | --- |
| `ro-crate-metadata.json` | The crate's metadata. |
| `main.nf` | The workflow. |
| `nextflow.config`, `nextflow_schema.json` | The pipeline's configuration and parameters schema. |
| `modules/fastqc.nf`, `modules/fastp.nf`, `modules/multiqc.nf` | The workflow's modules, one per step. |
| `README.md` | The pipeline's README. |
| `results/multiqc/multiqc_report.html` | The MultiQC report: an output. |
| `results/fastp/` | 6 files: each sample's two trimmed FASTQ files (as plain `.fastq`) and fastp report. |
| `results/fastqc/` | 8 files: an HTML report and a `fastqc_data.txt` for each of the four FASTQ files. |
| `execution_report.html` | Nextflow's execution report: an output of the run that no workflow parameter describes. |

Every file in the zip is a small text file, so that registering the run's files as DataFiles can be tried. The run's
inputs aren't in the zip: the samplesheet and the four FASTQ files it lists are referenced by URLs under
`https://data.example.org/fastq-qc/run-2026-12-01/`, which don't resolve.

## How it fits together

```mermaid
flowchart LR
    subgraph rocrate["RO-Crate 1.1"]
        desc["ro-crate-metadata.json<br/>CreativeWork"]
        root["./<br/>Dataset"]
    end

    subgraph workflow["The workflow: Workflow RO-Crate 1.0"]
        wf["main.nf<br/>File, SoftwareSourceCode,<br/>ComputationalWorkflow"]
        lang["#nextflow<br/>ComputerLanguage"]
        pin["#param-input, #param-min_quality,<br/>#param-adapter, #param-skip_trimming<br/>FormalParameter"]
        pout["#param-multiqc_report,<br/>#param-trimmed_reads,<br/>#param-fastqc_reports<br/>FormalParameter"]
    end

    subgraph run["The run: Workflow Run Crate 0.5"]
        act["#run<br/>CreateAction"]
        agent["#alex-example<br/>Person"]
        sheet["samplesheet.csv<br/>File, by URL"]
        reads["sample1_R1.fastq.gz ... ×4<br/>File, by URL"]
        pv["#pv-min_quality, #pv-adapter,<br/>#pv-skip_trimming<br/>PropertyValue"]
        report["results/multiqc/multiqc_report.html<br/>File, in the crate"]
        dirs["results/fastp/, results/fastqc/<br/>Dataset, with 6 and 8 files"]
        exec["execution_report.html<br/>File, in the crate"]
    end

    subgraph prov["The steps: Provenance Run Crate 0.5"]
        engine["#nextflow-engine<br/>SoftwareApplication"]
        org["#orchestrate<br/>OrganizeAction"]
        ctl["#control-fastqc ... ×3<br/>ControlAction"]
        howto["main.nf#FASTQC ... ×3<br/>HowToStep"]
        tool["#fastqc, #fastp, #multiqc<br/>SoftwareApplication"]
        stepact["#run-fastqc ... ×3<br/>CreateAction"]
    end

    desc -->|about| root
    root -->|mainEntity| wf
    wf -->|programmingLanguage| lang
    wf -->|input| pin
    wf -->|output| pout
    wf -->|step| howto

    act -->|instrument| wf
    act -->|agent| agent
    act -->|object| sheet
    act -->|object| reads
    act -->|object| pv
    act -->|result| report
    act -->|result| dirs
    act -->|result| exec
    sheet -->|exampleOfWork| pin
    pv -->|exampleOfWork| pin
    report -->|exampleOfWork| pout
    dirs -->|exampleOfWork| pout
    sheet -->|mentions| reads

    org -->|instrument| engine
    org -->|agent| agent
    org -->|object| ctl
    org -->|result| act
    ctl -->|instrument| howto
    ctl -->|object| stepact
    howto -->|workExample| tool
    stepact -->|instrument| tool
    stepact -->|object| reads
    stepact -->|result| dirs
    stepact -->|result| report
```

Left out of the diagram, to keep it readable:

- **The root dataset's `hasPart`** lists every data entity: the workflow's files, the samplesheet, the FASTQ files,
  the report, the two folders and the execution report. The folders' own `hasPart` list their files.
- **The steps' inputs and outputs in detail:** FASTQC and FASTP each take the four FASTQ files, and give the files
  in `results/fastqc/` and `results/fastp/`. MULTIQC takes the two folders, and gives the report.
- **People and profiles:** the workflow's creators, Alex Example and Sam Sample, with their organisation; and an
  entity for each profile the crate conforms to.

## How it meets the profiles

The three WRROC profiles build on each other: a Provenance Run Crate is a Workflow Run Crate, which is a Process Run
Crate. The root dataset's `conformsTo` names all three, at version 0.5, and Workflow RO-Crate 1.0.

### RO-Crate 1.1

| Requirement | In the example |
| --- | --- |
| A metadata descriptor, `about` the root dataset | `ro-crate-metadata.json`, which `conformsTo` RO-Crate 1.1 and Workflow RO-Crate 1.0. |
| A root dataset, with a name, description, licence and `datePublished` | `./`: "QC of the December 2026 sequencing batch", CC-BY-4.0. |
| Every data entity reachable from the root through `hasPart` | The root lists the files and folders, and each folder lists its files. |
| `@context` | The RO-Crate 1.1 context, and the WRROC terms context (`https://w3id.org/ro/terms/workflow-run/context`). |

### Process Run Crate

| Requirement | In the example |
| --- | --- |
| A `CreateAction` for the run, with an `instrument` | `#run`, whose `instrument` is `main.nf`. |
| Inputs as `object`, outputs as `result` | `object`: the samplesheet, the four FASTQ files and three parameter values. `result`: the report, the two folders and the execution report. |
| `startTime`, `endTime`, `actionStatus`, `agent` | 10:00:00 to 10:08:45, `CompletedActionStatus`, Alex Example. |
| A profile entity for each profile in `conformsTo` | A `CreativeWork` with a name and version for each. |

### Workflow Run Crate

| Requirement | In the example |
| --- | --- |
| The workflow as the root's `mainEntity`, typed `File`, `SoftwareSourceCode` and `ComputationalWorkflow` | `main.nf`, in the `#nextflow` language, version 1.2.0, with its creators and an MIT licence. |
| The workflow's parameters as `FormalParameter`s | 4 inputs (`input`, `min_quality`, `adapter`, `skip_trimming`) and 3 outputs (`multiqc_report`, `trimmed_reads`, `fastqc_reports`). |
| The run's `instrument` is the `mainEntity` | `#run` → `main.nf`. |
| Each input and output that a parameter describes links to it with `exampleOfWork` | The samplesheet, the three parameter values, the report and the two folders. |
| Values that aren't files as `PropertyValue`s | `min_quality` 25, `adapter` `CTGTCTCTTATACACATCT` and `skip_trimming` false. |
| Folders as `Dataset`s | `results/fastp/` and `results/fastqc/`, each listing its files with `hasPart`. |

### Provenance Run Crate

| Requirement | In the example |
| --- | --- |
| The workflow's steps as `HowToStep`s, in the workflow's `step` | `main.nf#FASTQC`, `main.nf#FASTP` and `main.nf#MULTIQC`, with their positions. |
| Each step's tool, linked with `workExample` | `#fastqc`, `#fastp` and `#multiqc`, `SoftwareApplication`s with their versions. |
| A `CreateAction` for each step's run, whose `instrument` is the tool | `#run-fastqc`, `#run-fastp` and `#run-multiqc`, with their own times, inputs and outputs. |
| The engine's work as an `OrganizeAction`, whose `instrument` is the engine and `result` the workflow's run | `#orchestrate`, by `#nextflow-engine` (Nextflow 24.10.0), giving `#run`. |
| A `ControlAction` for each step, linking the step to the run of it | `#control-fastqc` and so on: `instrument` the `HowToStep`, `object` the step's `CreateAction`. |

### Where it is looser than it could be

- **The FASTQ files have no `exampleOfWork`.** They reach the workflow through the samplesheet, so no parameter
  describes them. The samplesheet `mentions` them, to say which files it lists.
- **`contentSize` is a number.** Schema.org and the RO-Crate examples give it as text, such as `"381"`. SEEK reads
  either.
- **The samplesheet's `sha256` is made up,** as the file doesn't exist.

## How SEEK reads it

Registering the crate as a workflow run in SEEK gives:

| In the crate | In SEEK |
| --- | --- |
| `#run`'s name | The run's title, "Run of example-org/fastq-qc 1.2.0", if none is given. |
| The root's description and licence | The run's description, and its licence if "Use the RO-Crate's license" is ticked. |
| `#run`'s `startTime`, `endTime` and `actionStatus` | The run's start and end times, duration (8 minutes 45 seconds) and status, which can be filtered on. |
| `#run`'s `agent` | "Run by: Alex Example" on the run's page. |
| The step `CreateAction`s | "Steps: 3". |
| The root's `conformsTo` | "Conforms to:" the three run crate profiles, by name and version. |
| `#run`'s `object` and `result` | The inputs and outputs tables. Each folder is followed by its files, indented. |
| The samplesheet and FASTQ files, by URL | 5 input DataFiles, each referring to its URL. |
| The files in the crate | 16 output DataFiles, each with a copy of the file: the report, the 14 files in the two folders and the execution report. |
| The whole metadata | The run's RDF in the knowledge graph, with relative ids under `<run url>/crate/`. |

The DataFiles get the run's projects and a copy of its sharing policy, and their parameter, where there is one. The
two folders and the three parameter values aren't registered. The DataFiles are deleted with the run.

In the knowledge graph, the run's RDF also says:

- `<run> schema:subjectOf <run url>/crate/`;
- `<run> schema:instrument <workflow>` and `<workflow>?version=n`, if the run is registered against a public workflow;
- `<run> schema:producer <project>` for each of its projects;
- `<data file> schema:sameAs <file>` for each public DataFile, where `<file>` is the file's URL, or its IRI under
  `<run url>/crate/`.

## Changing the example

The crate was written for SEEK, so there is no licence to check. It was built and changed by scripts that aren't kept.
To change it, edit `ro-crate-metadata.json` in the zip, and add or change files in the zip to match. Then update the
tests that use it, through the `nextflow_run_crate` factory or the file's name. They count its inputs, outputs and
DataFiles, and check some of its files' names and sizes.
