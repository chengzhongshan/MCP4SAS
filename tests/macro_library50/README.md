# Live SAS validation through the Perl MCP server

## Round 1

The 50 cases call 17 primary macros from the supplied SAS autocall library.
The harness checks the earlier tracked programs, generators, and manifests
before it starts SAS. Sixteen primary macros had no earlier references in that
inventory. The prior `n26_longdsd2matlabmatrix` workflow tested basic pivots.
ML42 through ML44 exercise special missing values, numeric IDs, and export to a
selected SAS home. The harness runs only the case IDs in this directory.

Forty-six cases passed with the installed library, and four passed with
corrected macro copies. The export case exposed a missing `dir4local_sas_home`
argument in the Perl MCP server. The server now advertises the argument and
forwards it to the Perl runner. ML44 confirms that SAS opens the selected
directory and creates the matrix files there. Two macro library defects also
affected the output.
`dsd2matrix` passed `sorted` as a BY variable after sorting the input, and
`longdsd2matlabmatrix` wrote an incomplete column header on this Windows SAS
installation. [Run evidence](results.json) records the original failures and
the verification runs with the corrected macro copies.

Run the suite from the repository root in Cygwin with native Windows Python
and an existing `winlocal` SASPy configuration:

```bash
export PIPELINE_PYTHON_BIN="$(cygpath -am "$USERPROFILE/anaconda3/python.exe")"
perl tests/macro_library50/run_live.pl --live \
  --config "$(cygpath -am "$USERPROFILE/sascfg_winlocal_sasjava.py")" \
  --library "$(cygpath -au 'H:/F_Queens/360yunpan/SASCodesLibrary/SAS-Useful-Codes/Macros')" \
  --out "${TMPDIR:-/tmp}/mcp4sas-macro-library50-$(date +%Y%m%d_%H%M%S)-$$"
```

The harness starts its own loopback `server.pl` and uses the SASPy tool. Each
case has its own SAS source, an independently chosen expected value, and a
runtime success marker. The log must identify the source of each expected
macro in the supplied library. The export case uses a dedicated SAS home and
verifies the matrix and both label files. All other data stays in SAS WORK.

The output directory retains the generated SAS programs, MCP responses, and
logs. Use `--only ML44,ML45 --batch-size 1` with a new directory to investigate
specific new cases. With the original library files, the suite exits nonzero
for ML39 through ML41 and ML44. Apply the separate [library patch](library-corrections.patch)
from a copy of the library root with `git apply --ignore-space-change PATCH`.
Point `--library` to that copy's `Macros` directory to verify the four cases.

## Round 2

ML51 through ML100 cover 15 different primary macros, including regex lists,
quoted filters, missing-value summaries, descriptor queries, renaming, and
range scaling. The harness checks the primary macros against both the older
tracked test corpus and the first round. Round 2 submits `.sas` files whose
Windows paths contain a space and retrieves the finished jobs through MCP
PID polling.

Use the same command above with `--round 2` and a new output directory. Use
`--round 2 --only ML51,ML52` to select specific cases in this round. See the
[per-case results](results_round2.json) for the SAS run evidence.

The second round found eight library defects. They affected numeric list
indices, pipe-delimited filters, SQL missing counts, exact name matches, mixed
case prefix exclusions, singleton output, and ungrouped scaling. The
[round 2 library patch](library-corrections_round2.patch) was applied and
verified on a copy of the library. To reproduce those checks, apply that patch
from the copy's root using `git apply --ignore-space-change PATCH` and pass the
copy's `Macros` directory to `--library`.

## Round 3

ML101 through ML600 cover 20 additional primary macros. Each family crosses
five input shapes with five concrete inputs. The cases cover string and
macro argument handling, dataset and library lookup, descriptors, formats,
SQL expressions, matrix completion, statistical tails, and combinatorics.
The runner audits both earlier rounds and the tracked historical catalogs
before submitting SAS. Each case has a Perl-generated expected value and a
runtime marker. The saved evidence records source and expected-value hashes,
macro provenance, completion status, and the MCP input mode.

Use the Round 1 command with `--round 3` and a new output directory. The
default batch size is 25, which runs one family per SAS session. The suite
alternates inline SAS and Windows `.sas` paths containing a space. Add
`--only ML101,ML102` to run a subset. See the
[round 3 results](results_round3.json) for the live Windows SAS evidence.

All 500 cases finished with verified results. The original macro sources
passed 400 cases. The remaining 100 ran against four corrected macro copies.
The corrections address an autocall timeout, whole-word removal, SAS dataset
name length, and two-sided Z-score precision. From a copy of the library root,
apply the [round 3 library patch](library-corrections_round3.patch) with
`git apply --ignore-space-change PATCH` and point `--library` to the copy's
`Macros` directory to reproduce the corrected runs.

## Round 4

ML601 through ML1100 are original cases inspired by the online sample
collection. Each technique has 20 cases with independent Perl expectations.
The catalog identifies the sample title for each case and uses synthetic
records. The audit compares normalized SAS programs with the 600 preceding
generated cases and the tracked SAS programs before submitting any jobs.

```bash
export PIPELINE_PYTHON_BIN="$(cygpath -am "$USERPROFILE/anaconda3/python.exe")"
perl tests/macro_library50/run_live.pl --live --round 4 \
  --config "$(cygpath -am "$USERPROFILE/sascfg_winlocal_sasjava.py")" \
  --out "${TMPDIR:-/tmp}/mcp4sas-online-samples-$(date +%Y%m%d_%H%M%S)-$$"
```

The default batch size is 20. The full suite alternates Windows `.sas` paths
and inline requests, with asynchronous MCP status polling in both modes.
The tests caught a local HOME rewrite that treated a quoted SQL `~` separator
as a path. The regression keeps the literal separator while expanding paths
such as `~/report.txt`.
The [round 4 results](results_round4.json) record the audit, sample titles,
and evidence for each case.

## Round 5

ML1101 through ML1600 add 500 cases inspired by 18 online sample files. The
catalog pairs 25 techniques with 20 parameterized inputs each. It includes
indexed `MODIFY`, integrity constraints, temporary arrays, report columns,
catalog search order, and independently checked statistical results for
linear models, logistic regression, paired tests, and survival analysis.

Use the Round 4 command with `--round 5` and a new output directory. The runner
checks normalized sources against all 1,100 earlier catalog cases and the
tracked SAS programs. This round turns off ODS graphics and allows four minutes
per batch for model fitting and ODS table capture. The
[round 5 results](results_round5.json) record the sample titles, audit, and
verified result of each case.

### Run the sample suite on SAS OnDemand for Academics

Use an existing SASPy `oda` profile and an unused output directory:

```bash
perl tests/macro_library50/run_live.pl --live --target oda --round 5 \
  --out "${TMPDIR:-/tmp}/mcp4sas-oda-round5-$(date +%Y%m%d_%H%M%S)-$$"
```

The runner also accepts `--config` for an explicit SASPy configuration. The
sample rounds use SAS WORK in fresh sessions and exercise both inline and file
submission through a separate MCP server. All 500 Round 5 cases passed on
OnDemand across 25 submissions, using the same SAS source and expected values
as the Windows run. See the [SAS OnDemand results](results_round5_oda.json).

### Run the earlier rounds on SAS OnDemand

For rounds 1 through 3, give the harness a local copy of the required macro
library. Apply the round 1, 2, and 3 library patches linked above, then apply
the [OnDemand export patch](library-corrections_oda.patch) to the same copy.
The last patch writes row labels with a DATA step, which also works on Windows.

```bash
perl tests/macro_library50/run_live.pl --live --target oda --round 1 \
  --library /path/to/patched/Macros --out /path/to/new-output-directory
```

The harness selects the macros needed by each batch and writes their bytes to
lowercase autocall files under that session's SAS WORK. It sets
`oda_macro_loading: "none"` for these submissions so SAS can resolve the staged
files. The live logs confirm the actual autocall path. ML44 also checks the
matrix and both label files from inside SAS before the session closes.

Round 4 is self-contained. Use `--target oda --round 4` without `--library`.
The [earlier-round ODA results](results_rounds1_to4_oda.json) cover all 1,100
cases and compare their source hashes and outcomes with the Windows runs.

## Round 6

ML1601 through ML2100 cover 25 new techniques with 20 synthetic cases each.
They exercise age and week-number boundaries, quote and missing-value handling,
compiled DATA step functions, dataset generations, composite index metadata,
and report subtotals. Statistical checks include interrater agreement, PRESS
residuals, Cronbach alpha, cluster centroids, and randomized block designs.
SAS computes each result and compares it with an expectation derived in Perl.
For randomized designs, the assertions check allocation, uniqueness, and
coverage within each block or stratum.

The runner audits the new programs against the 1,600 earlier cases in this
catalog series and the tracked SAS files. It alternates between `.sas` file
and inline submission through the Perl MCP server. The cases use SAS WORK
and run without a user macro library.

```bash
perl tests/macro_library50/run_live.pl --live --round 6 --target oda \
  --out "${TMPDIR:-/tmp}/mcp4sas-oda-round6-$(date +%Y%m%d_%H%M%S)-$$"
```

For Windows SAS, use the Round 4 command with `--round 6`. To replay a
subset on either backend, add `--only ML1601,ML1602` and use a new output
directory. The [round 6 results](results_round6.json) compare the live status
and runtime assertions from both backends for every case.

## Round 7

ML2101 through ML2600 adapt techniques from the SAS book code collection to
original fixtures. The catalog pairs 25 techniques with 20 cases each and
records a book title for every case. It covers multi-file input, variable-width
records, catalog members, macro quoting, SQL metadata, ODS table capture, and
statistical procedures. Examples include adjusted group means, Gamma model
predictions, survival medians, and studentized residuals. Perl calculates the
expected values independently of SAS.

The runner checks for duplicate source against the 2,100 earlier catalog cases
and the tracked SAS programs. Both `.sas` file submission and inline submission
use the Perl MCP tool and asynchronous status polling. Synthetic data, generated
files, and intermediate tables stay in SAS WORK or SAS temporary filerefs.
The descriptor-list cases also verify that the local SAS HOME rewrite keeps
the `CATX` delimiter `~` intact.

```bash
perl tests/macro_library50/run_live.pl --live --round 7 --target oda \
  --out "${TMPDIR:-/tmp}/mcp4sas-oda-round7-$(date +%Y%m%d_%H%M%S)-$$"
```

For Windows SAS, use the Round 4 command with `--round 7`. Add
`--only ML2101,ML2102` to replay a subset with a new output directory. The
[round 7 results](results_round7.json) record per-case runtime checks on both
backends, together with the source and expected-value hashes.

## Round 8

ML2601 through ML3100 add 500 original fixtures inspired by 20 SAS book sample
collections. The catalog has 25 techniques, each with four input shapes and
five variants. Cases check indexed reads, BY-group lag queues, SQL multiset
operations, output metadata, and statistical results such as partial
correlations, Poisson rates with exposure offsets, random-intercept
predictions, and cumulative hazards. Perl derives the expectations separately
from the SAS programs.

The harness compares normalized source against 2,600 earlier catalog cases
and the tracked SAS programs. It submits through the Perl MCP server using
both inline code and `.sas` files. The fixtures keep their data in SAS WORK.

```bash
perl tests/macro_library50/run_live.pl --live --round 8 --target oda \
  --out "${TMPDIR:-/tmp}/mcp4sas-oda-round8-$(date +%Y%m%d_%H%M%S)-$$"
```

For Windows SAS, use the Round 4 command with `--round 8`. Add
`--only ML2601,ML2602` to replay a subset with a new output directory. The
[round 8 results](results_round8.json) record the book references, source and
expectation hashes, and each backend's verified runtime assertions.

## Round 9

ML3101 through ML3600 add 500 original fixtures inspired by 18 SAS book sample
collections. The catalog covers 25 techniques with four input shapes and five
variants each. The cases check binary and delimited I/O, positional updates,
dataset metadata, SQL, and statistical results such as Fisher's exact test,
Kruskal–Wallis and log-rank statistics, and predictions from a stored model.
Perl calculates the expected values independently of SAS.

The harness checks normalized source against the 3,100 earlier catalog cases
and the tracked SAS programs. It submits inline code and `.sas` files through
the Perl MCP server. Generated files and tables use SAS temporary storage.
The `PROC TRANSPOSE LET` cases intentionally exercise duplicate-ID warnings.

```bash
perl tests/macro_library50/run_live.pl --live --round 9 --target oda \
  --out "${TMPDIR:-/tmp}/mcp4sas-oda-round9-$(date +%Y%m%d_%H%M%S)-$$"
```

For Windows SAS, use the Round 4 command with `--round 9`. Add
`--only ML3101,ML3102` to replay a subset with a new output directory. The
[round 9 results](results_round9.json) record the book references, source and
expectation hashes, and verified runtime assertions for both backends.

## Round 10

ML3601 through ML4100 add 500 original fixtures inspired by 18 SAS book sample
collections. The catalog covers 25 techniques with four input shapes and five
variants each. Cases exercise packed and fixed-column input, dataset views,
index metadata, macro variable ranges, SAS missing-value codes, and statistical
results including Kendall's tau-b, stratified standard errors, and Cook's
distance. Perl calculates the expected values independently of SAS.

The live runner audits the sources against the 3,600 earlier catalog cases and
tracked SAS programs. It submits both inline code and `.sas` files through the
Perl MCP server. The fixtures use synthetic data in SAS temporary storage.

```bash
perl tests/macro_library50/run_live.pl --live --round 10 --target oda \
  --out "${TMPDIR:-/tmp}/mcp4sas-oda-round10-$(date +%Y%m%d_%H%M%S)-$$"
```

For Windows SAS, use the Round 4 command with `--round 10`. Add
`--only ML3601,ML3602` to replay a subset with a new output directory. The
[round 10 results](results_round10.json) record the book references, source and
expectation hashes, and verified runtime assertions for both backends.

## Round 11

[ML4101–ML4600](cases_round11.pl) exercise 25 macros from a local SAS autocall
library. Each macro has four input patterns and five variants per pattern.
The Perl generator supplies synthetic data and calculates the expected results.
The SAS programs call the macros by name. The macro implementations stay in
the local library.

| Cases | What the checks cover |
| --- | --- |
| ML4101–ML4200 | Recover beta parameters, expand stepped ranges, quote delimiters, inspect open datasets and validate V7 names |
| ML4201–ML4300 | Rename columns and tables, preserve excluded keys, form cross products and split numeric groups |
| ML4301–ML4400 | Partition wide tables, filter rows and columns, complete a sparse grid, transpose long labels and check square vertices |
| ML4401–ML4500 | Recover regression coefficients, compare residuals, check percentile ties and missing values, sample columns and verify group summaries |
| ML4501–ML4600 | Check bin boundaries, split and recombine synthetic binary pairs and verify shuffled values and their original keys |

### Inspect the programs without SAS

In Cygwin Bash, run these commands from the repository root. The second
command writes all 500 standalone test files to a new folder. Omit `--out`
to print only the audit. Prior cases are read for comparison and never
submitted. The audit removes comments, case labels and the shared assertion
wrapper before comparing the executable code.

```bash
perl tests/macro_library50/test_round11.pl
perl tests/macro_library50/run_live.pl --round 11 --audit-only \
  --out "SAS_Output_macro11_sources_$(date +%Y%m%d_%H%M%S)"
```

### Run through the Perl MCP server on Windows

Use your Windows SAS installation, a native Windows Python with SASPy and
pywin32, and the autocall files listed in [the run report](results_round11.json).
Change the two local paths below to match your installation. The harness starts
its own loopback `server.pl`. No SAS OnDemand login is needed.

```bash
export PIPELINE_PYTHON_BIN="$(cygpath -am "$USERPROFILE/anaconda3/python.exe")"
library="$(cygpath -au 'H:/path/to/SAS-Useful-Codes/Macros')"
perl tests/macro_library50/run_live.pl --live --round 11 \
  --target winlocal_com --config install/sascfg_windows_local_com.py \
  --library "$library" --out "SAS_Output_macro11_$(date +%Y%m%d_%H%M%S)"
```

To inspect a single test, add `--only ML4141 --batch-size 1` and use a new
output folder. See `ML4141.sas` for the generated program, `ML4141.log` for
the SAS log, `ML4141.mcp.json` for the server response and `results.json` for
the verdict. The live suite alternates file and inline submissions. A pass
requires one runtime marker per case, a clean completed job, and SAS log
evidence that the requested macros and helpers came from the supplied library.

### Run the same cases on both SAS systems

Use Cygwin Bash in the repository root. Keep the `library` variable from
the previous example. Choose a Windows Python with SASPy and pywin32 for
local SAS, and a Python configured for SAS OnDemand for the remote run.
Set `oda_cfg` to your private SASPy configuration file.

**Before using OnDemand**, check that you can send the selected macros and
helpers to your SAS account. The harness writes them to the session's
temporary WORK folder with lowercase filenames and checks which files SAS
loaded. It leaves your permanent `~/Macros` library alone. Keep the output
directories private. The submitted programs can contain the macro sources.

```bash
win_python="$(cygpath -am MCP4SAS_Use_Python/.venv/Scripts/python.exe)"
oda_python="$(cygpath -am "$USERPROFILE/anaconda3/python.exe")"
oda_cfg="sascfg_personal.py"
stamp="$(date +%Y%m%d_%H%M%S)"

for runner in perl-mcp python-files python-script; do
  case "$runner" in
    perl-mcp)      batch=20 ;;
    python-files)  batch=40 ;;
    python-script) batch=30 ;;
  esac
  common=(--live --round 11 --runner "$runner" --library "$library" --batch-size "$batch")
  PIPELINE_PYTHON_BIN="$win_python" perl tests/macro_library50/run_live.pl "${common[@]}" \
    --target winlocal_com --config install/sascfg_windows_local_com.py \
    --out "SAS_Output_${stamp}_${runner}_win" || break
  PIPELINE_PYTHON_BIN="$oda_python" perl tests/macro_library50/run_live.pl "${common[@]}" \
    --target oda --config "$oda_cfg" --out "SAS_Output_${stamp}_${runner}_oda" || break
done
```

`perl-mcp` starts the Perl MCP server. The other choices invoke
`run_sas_codes_or_files_in_ODA.py` and `run_sas_codes_or_script_in_ODA.py`
directly. They share the same Python implementation. Each alternates
`--file` with `--code -` (standard input) and saves HTML without opening
browser tabs. Look in each batch directory for `result.json`,
`output.html.info.txt` and `output.html.run.status.json`.

To compare complete runs, pass one or more result directories to the command
below. It checks the 30 library files, all 500 programs, expected results,
runtime markers and job status against the original Windows run. It also
checks the submitted Python programs for unexpected changes or macro uploads.

```bash
perl tests/macro_library50/compare_round11.pl --library "$library" "SAS_Output_${stamp}_"*
```

### Verified results on 19 December 2026

The [comparison report](results_round11_comparison.json) covers the same 500
cases in each run. Each used 260 programs from files and 240 from inline
code or standard input. All six runs finished with zero SAS errors.

| Entry point | Windows SAS via COM | SAS OnDemand | Jobs per system |
| --- | --- | --- | --- |
| Perl MCP server | 500/500 | 500/500 | 25 |
| Python `files` command | 500/500 | 500/500 | 13 |
| Python `script` command | 500/500 | 500/500 | 17 |

The report sums elapsed time once per job. Batch sizes differed and the
Windows Python runs overlapped, so these times cannot establish which runner
is faster. Each run logged the same 40 SQL warnings. Windows SAS also logged
40 conversion notes per run. The OnDemand logs omitted SAS notes, so the
report records those counts as `null`.

### Original Windows MCP run

On 19 December 2026, all 500 cases passed in 25 jobs with 260 programs
submitted from files and 240 as inline code. The jobs took 482 seconds in
total. The audit found no matching programs among 4,100 prior catalog cases
and 5,609 tracked SAS files. The 25 primary macro names were also new to the
test inventory. The [report](results_round11.json) records the source and
expected-value hashes, the 30 macro and helper file hashes, and each job's
timing and status. It contains no library definitions or raw logs.

- The pilot showed that SAS interpreted the separators `|`, `+` and `~` as
  operators in a macro condition. The tests now mask these literal arguments
  with `%str`. MCP4SAS explains the quoting options in its error summary.
- The final run had zero SAS errors. `filter_longform_dsd4matrix` and
  `sparse_mut_tb2full_long_tb` each issued 20 warnings about replacing a table
  while reading from it. All checked cells matched the expected results.
  For production data, write to a separate table and verify it first.
- `quantile4dsd` and `geno2allelecolumns` each produced 20 type conversion notes.
  The tests verify the resulting values. The original macro files were unchanged.

GitHub Actions checks the generator, recorded results and duplicate detection
offline. Live tests require the matching autocall files and access to the
selected SAS system.
