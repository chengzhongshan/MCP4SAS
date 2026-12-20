# How long do the six MCP4SAS examples take?

On 19 December 2026, running all six [examples](../examples/poc/README.md)
on SAS OnDemand took about **3 minutes 42 seconds with Perl** and
**3 minutes 10 seconds with Python** after the changes. The largest example,
`multi_gwas_gtf`, accounted for nearly half the time in each run.

## What changed?

Before sending a program to SAS, MCP4SAS checks its syntax, identifies
macros and looks for files it needs to upload. Several checks used to
read the same large program from beginning to end.

- Perl now shares one scan across checks in the same submission. It compares
  the full text and encoding, so even a one-character edit triggers a new scan.
  The cache holds at most one program and ends with the command.
- Python reuses the existing analysis when it rewrites file paths. It skips
  extra scans when a program contains no home path or PRINTTO reference.
- Both runners count source lines as they advance through macro definitions.
  The regression tests check that error messages still point to the right lines.

On `multi_gwas_gtf`, the median Perl preflight fell from **24.28 to 2.36 seconds**
over three trials per build. Python preparation fell from **8.58 to 3.16 seconds**
over five trials per build. The Python measurement included dependency planning,
path preparation, home expansion and the PRINTTO check. These local measurements
exclude SAS execution and cover different parts of each runner.

## Live results

Times are seconds for all six commands. The last column compares the updated
runners with the [starting revision](https://github.com/chengzhongshan/MCP4SAS/commit/518547e84cbaf21c632c0609b4cd6c2c56bcc4c4).

| SAS system | Runner | Previous `1d47aef` | Starting `518547e` | Updated | Elapsed time saved |
|---|---|---:|---:|---:|---:|
| OnDemand | Perl | 303.2 | 297.7 | 222.1 | 25.4% |
| OnDemand | Python | 204.0 | 202.4 | 189.8 | 6.2% |
| Windows IOM | Perl | 715.1 | 731.0 | 596.5 | 18.4% |
| Windows IOM | Python | 363.0 | 398.4 | 337.9 | 15.2% |

Each cell represents one live suite. Machine load, network traffic and SAS
processing time affect these numbers. The two Git revisions used identical
Python runner code. Their different timings illustrate the variation.

OnDemand submissions ran sequentially. The time spent inside the six Perl
submission requests stayed nearly constant at 111 and 110 seconds. The
remaining time, including startup, preparation, transfers and validation,
fell from about 187 to 112 seconds.

Some Windows runs overlapped. The updated Python suite took 594.7 seconds
alongside another local SAS session and 337.9 seconds when repeated alone.
The table uses the separate run. For a fair comparison on your computer,
run one suite at a time.

## What was checked?

All 78 executions passed. The 12 main suites and one Windows repeat each
performed 11,929 file, row-count and numerical checks. Each suite produced
30 CSV files, eight PNGs, eight SVGs and one SAS template. All 517 comparisons
against the previous Perl output on the same SAS system matched byte for byte.
This verifies that the saved examples produced the same results on each system.

Each suite retained 23 SAS warnings. Seven concerned large graphics, 14
concerned SQL statements reading from the table they create, and two concerned
inactive output destinations. Review these warnings before adapting an example
to your own data.

## Repeat the comparison

We used Cygwin Perl 5.44.0, Windows Python 3.13.11 and SASPy 5.104.0 with
the `oda` and `winlocal` profiles. We checked the program and input hashes
against the [manifest](../examples/poc/manifest.json) before and after each suite.

After [setting up a SAS connection](../examples/poc/README.md), run the
following in Bash or Cygwin from the project root. Choose one runner and
one configured profile per run.

```bash
export SASPY_CFGNAME=oda       # or winlocal for Windows IOM
export SASPY_CONFIG_NAME="$SASPY_CFGNAME"
export SAS_ODA_AUTOLOAD_MACROS=0 PERLMCP_SASPY_LOAD_MACROS=0 OPEN_RESULT=0
runner=(perl examples/poc/run_example.pl)
# For Python, replace the preceding line with the following line
# runner=(python examples/poc/run_example.py)
session="poc_${SASPY_CFGNAME}_$(date +%s)_$$"
for example in hello forest oncoprint clustergram gene_gtf multi_gwas_gtf
do
  time "${runner[@]}" --case "$example" --session-id "$session" || break
done
```

Add the six `real` times. The first includes session startup. The other
five reuse the same session. The totals include output collection and
validation. Close the session after the last case, outside the timed interval.
