# Plot GTEx V8 expression in SAS OnDemand

Start with two genes, MAP3K19 and CXCR4. The [Perl helper](../tools/prepare_gtex_v8.pl)
downloads a small expression file for each gene on your computer. The
[SAS macro](../examples/sas_macros/Boxplots4GenesInGTExV8.sas) reads those files
and draws two figures. You can rerun the plots without downloading any data again.

If you already have expression values in a long SAS table, skip to the
[cache-only example](#cache-only-alternative). If you have a local copy of the
whole matrix, you can [extract the rows offline](#start-with-a-local-matrix).

## 1. Prepare the gene files once

Open a Bash or Cygwin terminal in the MCP4SAS folder. The helper uses curl and
Perl with `JSON::PP`, `Compress::Zlib` and `IO::Compress::Gzip`. For automatic
upload, [configure SAS OnDemand](../README.md) and create the folder
`data/GTEx_V8` under your SAS home directory in SAS Studio first.

Replace `YOUR_ACCOUNT` with the name in your SAS home path. Use a fresh local
output folder. Both the upload and the plots use the ODA profile.

```bash
perl tools/prepare_gtex_v8.pl --genes "MAP3K19 CXCR4" \
  --out SAS_Output_GTEx_pair --check-portal \
  --mcp4sas . --oda-dir "/home/YOUR_ACCOUNT/data/GTEx_V8"
```

For manual upload, omit the last line and the preceding backslash. Upload
`gtex8_MAP3K19.tsv.gz` and `gtex8_CXCR4.tsv.gz` to the same SAS folder without
extracting them. Keep upload logs local because they can contain your account path.

The helper reads the [UCSC GTEx V8](https://cells.ucsc.edu/?ds=gtex8) index and
sample metadata, then requests just the byte ranges for your genes. It rejects a
full-file response, an incomplete row or duplicated sample IDs. The optional
`--check-portal` check compares sorted TPM values within each tissue against
the [GTEx Portal](https://gtexportal.org/api/v2/expression/geneExpression?gencodeId=ENSG00000176601.12&datasetId=gtex_v8),
allowing for rounding. Sample IDs come from UCSC. The Portal check verifies
distributions only.

## 2. Open both plots

Run this command from the same terminal. It sends the macro definition and
[example program](../examples/gtex_v8_boxplots.sas) together, so no personal
macro library is required. If you used a different SAS folder, edit the
`libname` in the example first.

```bash
cat examples/sas_macros/Boxplots4GenesInGTExV8.sas examples/gtex_v8_boxplots.sas |
  perl run_sas_codes_or_files_in_ODA.pl --saspy-cfgname oda \
    --oda-macro-loading none --open-html --code -
```

In SAS Studio, submit the macro definition followed by the example in the same
session. The HTML report shows expression across 54 tissues, then Lung and
Testis grouped by sex. Female boxes are coral and male boxes are blue.
When both groups are present, female boxes appear on the left. Testis contains
only male samples here. The final table should show 17,382 samples per gene,
zero missing expression values and zero difference from `log2(TPM + 1)`.

## 3. Reuse the data

| Goal | UseGeneratedDsd | Lib4PreviousDsd | PreviousDsd |
| --- | --- | --- | --- |
| Read the prepared files in a new session | 0 | GTEx | Ignored |
| Change the filter or grouping in the same session | 1 | WORK | tgt |
| Plot from a previously saved long table | 1 | GTEx | Name of your saved table |

Mode 0 creates `WORK.TGT` for reuse and writes the rows shown in the figure
to the WORK table named by `dsdout`. Mode 1 preserves the existing expression
scale. Give each plot its own output name. The macro stops if a WORK output
exists unless you choose `replace=1`. It never updates a permanent SAS table.

To add R3HDM1 and LCT, rerun step 1 with just those names and a new local
folder. Existing gene files are protected. Change the example's `%let genes=`
line to `%let genes=MAP3K19 CXCR4 R3HDM1 LCT;`. For four panels, try
`boxplot_width=1200, boxplot_height=1500`. The first gene sets the tissue
order by descending mean log expression. Each panel has its own vertical scale.

If SAS ends during a full matrix import, inspect the saved log and
`output.run.status.json`. A terminated session alone cannot identify the
resource limit. The commands above avoid the full import. If a compact file
is missing, the macro can use an existing wide `EXP_ALL` or `TARGET_GENES`
table with `HEADERS` and `UMAP`, or it reports the missing genes. It never
starts a network download from SAS.

## Cache-only alternative

`examples/sas_macros/Boxplots4GenesInGTExV8_Cached.sas` defines
`%Boxplots4GenesInGTExV8_Cached` for an existing long table. It needs the following columns.

- `rownames` with a gene symbol, or an identifier ending in `|SYMBOL`
- numeric `exp` with expression already transformed as intended for plotting
- `cluster`
- `sex` for `bysex=1`, or `Tissue` otherwise.

It filters the requested genes, checks each is present after optional WHERE
filtering, writes a separate output table and draws the panels. It preserves the
expression scale and the cache. Missing input, invalid columns and requests with
`UseGeneratedDsd=0` fail with an actionable error. There is no HTTP or full-matrix
download path. Existing outputs require explicit `replace=1`, and the output
member name must differ from the source cache member.

Replace the example path with your prepared data folder.

```bash
{
  cat examples/sas_macros/Boxplots4GenesInGTExV8_Cached.sas
  cat <<'SAS'
libname GTEx '/home/YOUR_ACCOUNT/PREPARED_DATA_FOLDER';
%Boxplots4GenesInGTExV8_Cached(
  genes=MAP3K19 R3HDM1,
  dsdout=exp,
  bysex=1,
  UseGeneratedDsd=1,
  PreviousDsd=tgt,
  Lib4PreviousDsd=GTEx,
  WhereFilters4Boxplot=%str(),
  boxplot_width=1200,
  boxplot_height=1000
);
SAS
} | perl run_sas_codes_or_files_in_ODA.pl --saspy-cfgname oda --oda-macro-loading none --open-html --code -
```

## Start with a local matrix

If you already have a UCSC-style matrix, extract the header and matching
rows in one pass.

```bash
perl tools/subset_gtex_expression.pl \
  --input /path/to/exprMatrix.tsv.gz \
  --genes 'MAP3K19 R3HDM1' \
  --output gtex_two_genes.tsv
```

This produces a wide TSV. Join the sample annotations and reshape it into a
long table before using the cache-only example. The wide TSV and the per-gene
gzip files have different layouts.

## Verification

Run the Perl checks without a network connection or SAS account.

```bash
perl tests/gtex/test_prepare.pl
perl tests/test_gtex_expression_subset.pl
```

A live SAS OnDemand check used MAP3K19, CXCR4, R3HDM1 and LCT. The four
indexed expression rows totaled 193,143 compressed bytes, in addition to
the index, sample metadata and Portal responses. All 69,528 measurements
matched the expected transformation. Using only the four compact files
produced the same four-gene plot and both sex-grouped plots as using the
additional SAS sample table.
