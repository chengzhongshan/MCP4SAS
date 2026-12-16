# SAS System for Statistical Graphics, First Edition

This Perl test runner reads Michael Friendly’s 1991 SAS companion text and
submits the assembled program through the MCP4SAS server. It covers **41
cases** from the supplied file. The cases load and count the 14 inline
datasets, exercise all 25 macro definitions including the Version 5 and
Version 6 variants, and run the two explicit GPLOT examples in the
documentation. Figure checks require drawing elements in the SVG embedded
in the SAS HTML output.

## Run the tests

Supply your own copy of the book's companion text and an existing SASPy
profile with SAS/GRAPH, SAS/STAT, and SAS/IML. The runner builds programs and
stores results in a new directory. It leaves the source text unchanged.

```bash
book='/mnt/h/F_Queens/360yunpan/SASCodesLibrary/SAS PDF/sas online samples/SAS System for Statistical Graphics, First Edition.txt'
export PIPELINE_PYTHON_BIN="$(cygpath -am "$USERPROFILE/anaconda3/python.exe")"

perl tests/statistical_graphics_book/run.pl --book "$book" \
  --profile winlocal --config "$USERPROFILE/sascfg_winlocal_sasjava.py" \
  --out SAS_Output_statgraphics_winlocal

perl tests/statistical_graphics_book/run.pl --book "$book" \
  --profile oda --out SAS_Output_statgraphics_oda
```

Use `--prepare-only` to inspect `book.sas` and `manifest.json` without
connecting to SAS. After a live run, `results.json` records the source hash,
case outcomes, row counts, plot counts, and the path to the HTML report.
`mcp.log` preserves the full SAS log.

## Inputs and SAS 9.4 compatibility

- The original data cards supply the 14 book datasets. The two-way
  contingency and response matrices in [fixtures.sas](fixtures.sas) are
  deterministic synthetic inputs for the correspondence and two-way macros.
- The generated program closes an unterminated comment before the salary
  example, gives the duplicated macro names distinct aliases, and bypasses
  the CMS-only shell commands for the format helper.
- The boxplot adapts variable-name comparison to mixed-case column metadata.
  The stars macro prints the requested identifier. The older partial
  regression macro uses the companion Version 6 routine for SAS 9.4 axis
  drawing. The LOWESS tests use a character year label from the original
  numeric year because IML requires character row names.
- The original printer plots run with a bounded line width and page size.
  The Version 5 and Version 6 listings run on the configured SAS 9.4 targets.
