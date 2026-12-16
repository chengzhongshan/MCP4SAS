# Meta-analysis book examples

This Perl harness runs the 107 numbered sections in the companion text for
*Integrating Results through Meta-Analytic Review Using SAS Software* by
Morgan C. Wang and Brad J. Bushman, publication 55810. Supply your own copy
of the companion text. The harness writes the assembled program, HTML and
logs to a new output directory. SAS datasets are confined to the session's
WORK tree. Use a SAS installation with SAS/STAT, SAS/IML and SAS/GRAPH.

From the MCP4SAS repository root in Cygwin, run the examples using your
existing Windows SAS and SAS OnDemand profiles.

```bash
book='/mnt/h/F_Queens/360yunpan/SASCodesLibrary/SAS PDF/sas online samples/Integrating Results through Meta-Analytic Review Using SAS Software.txt'
export PIPELINE_PYTHON_BIN="$(cygpath -am "$USERPROFILE/anaconda3/python.exe")"

perl tests/meta_analysis_book/run.pl --book "$book" \
  --profile winlocal --config "$USERPROFILE/sascfg_winlocal_sasjava.py" \
  --out SAS_Output_meta_book_winlocal

perl tests/meta_analysis_book/run.pl --book "$book" \
  --profile oda --out SAS_Output_meta_book_oda
```

Use `--prepare-only` to inspect the generated program without connecting to
SAS. `results.json` contains a per-section result, SAS errors and warnings,
source digests, and the runner completion state. Open `book_result/sas_res_*.html`
for the SAS listing and embedded graphics. The full log is in
`book_result/output.html.info.txt`. Section `4.5b` denotes the second
heading numbered `4.5` in the source.

## Test inputs and compatibility changes

- Section 2.1 supplies the original 20 bone-study rows. The runner uses
  them for `bone.dat` and derives the missing `EX27` and `EX213` datasets.
  Other inline tables are used as supplied.
- The deterministic inputs in [fixtures.sas](fixtures.sas) provide
  `CH3.COHEN83`, `CH6.EX62`, `CH6.EX64`, `CH7.EX71A`, `CH7.EX71B`,
  and `CH7.DATA72A` through `DATA72C`. Their purpose is to exercise the
  listings with plausible input shapes. Values from these cases are
  synthetic.
- A fixed-effect inverse-variance pooling macro stands in for the omitted
  `WAVGMETA` definition. The chapter 9 listings reuse the fitted REML
  estimates and confidence limits for the omitted `EX92OUT2` and
  `EX99OUT2` datasets. The suite checks execution with these inputs.
  It does not establish numerical agreement with the printed book.
- The runner supplies missing CARDS delimiters, uses temporary PNG
  filerefs for CGM exports, loads `CIQQPLOT` before its first use, links
  the simulated funnel plot to its generated dataset, and updates the
  obsolete `EST` column reference in PROC MIXED output to the current
  `Estimate` column. It also aligns the factor-list variables in 9.3
  with the input names required by the `WITHIN` macro.
- Section 3.3 checks that `FUNNELIN` compiles. Its Display Manager prompts
  require an interactive terminal. Section 3.4 exercises the funnel plot
  by supplying the prompt values as macro arguments. SAS may warn that
  legacy AXIS statements are ignored for ODS Graphics box charts.
