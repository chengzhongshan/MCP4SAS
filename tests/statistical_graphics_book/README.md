# SAS System for Statistical Graphics, First Edition

This Perl test runner reads Michael Friendly’s 1991 SAS companion text and
submits the assembled program through the MCP4SAS server. It covers **41
cases** from the supplied file. The cases load and count the 14 inline
datasets, exercise all 25 macro definitions including the Version 5 and
Version 6 variants, and run the two explicit GPLOT examples in the
documentation. Figure cases require an embedded image. Selected cases also
check the rendered labels or tick marks. The `TWOWAY` cases check the
underlying fitted values and Tukey test as well as the FIT plot.

## Run the tests

The full book runs in one SAS job. It has a 420-second time limit.
On a busy computer, add `--timeout 1200` to allow up to 20 minutes.
If a run times out, keep its logs and choose a fresh output directory.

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

- The original data cards supply the 14 book datasets. The reaction times
  for `TWOWAY` come from Table 7.2. The `CORRESP` cases still exercise the
  macros with a deterministic synthetic contingency table.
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

## Published examples used by the figure tests

| Cases | Book reference and inputs |
| --- | --- |
| `boxaxis`, `boxanno` | Output 4.17 uses weight, price, and mileage from AUTO. Output 4.18 uses income and infant mortality from NATIONS. |
| `lowess_v5`, `lowess_v6` | Output 4.15 smooths mileage against weight. Output 5.3 smooths the Broadbalk wheat yield difference against year. |
| `contour` | Output 4.20 uses iris petal width and sepal width with 75% ellipses. |
| `nqplot`, `partial_v5`, `partial_v6` | Outputs 5.14 and 5.28 use the Duncan prestige regression with education and income. |
| `boxplot` | Output 6.8 uses notched infant mortality boxplots by region. |
| `scatmat`, `stars`, `biplot_example` | Output 8.5 uses the four iris variables. Outputs 8.6 and 8.7 use the 15 lightest and 15 heaviest complete AUTO records. Output 8.13 uses standardized state crime rates. |
| `outlier` | Output 9.4 uses the mammals’ teeth dataset. The harness renders the macro’s chi-square Q-Q plot and checks for the three outlier labels. |
| `twoway_v5`, `twoway_v6` | Outputs 7.24 and 7.27 use the three-by-three reaction-time table. The SAS 9.4 FIT axis and grid share a data window with ticks at 0, 2, …, 12 seconds. Both variants must reproduce all nine fitted values from Output 7.25, eight displayed residuals, and Tukey `F = 64.79347`. |

The test also uses the published Duncan dotplot example with education as
the ordering variable. The density, symmetry, and plotting-helper cases
use companion data and test inputs to exercise the documented graphics.
These checks verify the plotted data and selected visible features on
SAS 9.4. Device fonts and layout can differ from the printed pages.
When the Windows IML driver draws text as outlines, the test checks the
axis coordinates sent to SAS and confirms that the FIT SVG was emitted.
