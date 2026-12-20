# MCP4SAS in Python

The independent Python runtime and utility port lives here. Executable Python
entry points are beside the corresponding Perl files, so you can choose a
runtime without moving your SAS programs. The Python runtime never launches
Perl. Existing Perl files and the VS Code extension's default runtime are unchanged.

Python **3.10 or later** is required. Use native Windows Python, macOS Python or
Linux Python. Native Windows execution does not need Cygwin. SAS ODA still needs
Java, the three SAS encryption JARs, your private SAS account and network access
on outbound TCP 8591. Local SAS requires its own licensed installation.

**Already installed through the Windows VS Code extension?** In the Cygwin
terminal, open the folder that contains `server.pl`. The first command opens
the summary in your browser. The second saves the clustergram example for
review.

```bash
python run_sas_codes_or_files_in_ODA.py --open-html --file examples/basic_summary.sas
python examples/poc/run_example.py --case clustergram
```

To look up GTEx macros and open the formatted results, run this command.

```bash
python run_sas_codes_or_files_in_ODA.py --open-html --code '%macroparas(macrorgx=GTEx);proc print;run;'
```

Both runners show the completion status and paths to the HTML report and SAS
log. With Python, add `--print-sas-log` to read the full log in the terminal
or use `--json` for structured output without opening a browser.

After Quick Setup has installed and configured the compatible project SASPy
environment, the direct runner finds it automatically. You do not need a
PowerShell activation command. This reuses an installed environment; it does
not install missing packages or replace your SAS credentials. The Python MCP
server has separate dependencies and client setup, described below.

## Install in a separate Python environment

From the repository root, on Windows PowerShell:

```powershell
py -3 -m venv MCP4SAS_Use_Python/.venv
& ./MCP4SAS_Use_Python/.venv/Scripts/python.exe -m pip install -r MCP4SAS_Use_Python/requirements.txt
& ./MCP4SAS_Use_Python/.venv/Scripts/python.exe MCP4SAS_Use_Python/install.py
```

On macOS or Ubuntu:

```bash
python3 -m venv MCP4SAS_Use_Python/.venv
MCP4SAS_Use_Python/.venv/bin/python -m pip install -r MCP4SAS_Use_Python/requirements.txt
MCP4SAS_Use_Python/.venv/bin/python MCP4SAS_Use_Python/install.py
```

On Ubuntu, install `python3-venv` if Python reports that venv support is absent.
The configurator searches bounded standard Java/JAR locations and reuses your
existing files. If it cannot find the three encryption JARs, download and extract
them from [SAS](https://support.sas.com/downloads/package.htm?pid=2494), then rerun:

```text
python MCP4SAS_Use_Python/install.py --jars-dir /path/to/extracted/jars
```

After installation, the direct SAS runner automatically relaunches with a
compatible project environment when the active Python cannot import SASPy. It
searches `PIPELINE_PYTHON_BIN`, `.venv-pipeline`, and this folder's `.venv`;
activation is not required for the runner. An explicit `PIPELINE_PYTHON_BIN`
must be valid; it is not silently replaced. Candidate interpreters must match
the current platform. This does not install missing
packages. For the MCP server and other Python commands, use or activate the
environment explicitly:

```powershell
./MCP4SAS_Use_Python/.venv/Scripts/Activate.ps1
```

```bash
source MCP4SAS_Use_Python/.venv/bin/activate
```

If PowerShell blocks activation, use the full executable path shown above. The
generated credential-free configuration is stored under
`.saspy-config/` here. An explicit `--saspy-cfgfile` or `SASPY_CFGFILE` takes
precedence, so established private SASPy profiles can still be used.

## Run SAS without an AI agent

Try the first command as written. For the file examples, replace `analysis.sas`
and `/path/to/my/Macros` with your own paths.

```bash
python run_sas_codes_or_files_in_ODA.py --open-html --code 'proc print data=sashelp.class; run;'
python run_sas_codes_or_files_in_ODA.py --open-html --file analysis.sas
python run_sas_codes_or_files_in_ODA.py --open-html --file analysis.sas --macro-dir /path/to/my/Macros
```

Keep `--open-html` to open the saved report in your default browser. This
overrides `OPEN_RESULT=0` in the VS Code **MCP4SAS Runtime** terminal.
Use `--no-open-html` to save the file for later, or `--no-html-info` to skip
saving it. Background MCP jobs and Python's `--json` mode keep the browser
closed.

If the report stays closed, open the file listed after `HTML output saved to`.
To check whether your computer can launch a browser, run this command.
It does not start SAS or open a window.

```bash
python MCPDeps/result_browser.py --check
```

See the [browser troubleshooting guide](../docs/RUNNER_CLI_PARITY.md#open-save-without-opening-or-diagnose)
for the Windows, Cygwin, macOS and Linux launchers.

Local `%include` files, called local macros and their dependencies are inspected
recursively. The runtime uploads required source/data files, rewrites their
execution copies and leaves the originals unchanged. Multiple transfers use the
existing verified ZIP protocol. Conflicting upload basenames fail before a
transfer, rather than silently overwriting each other.
If an explicitly supplied `--macro-dir` path is missing or unreadable, MCP4SAS falls back to the process
working directory (the VS Code workspace directory when launched there) and
records a warning in the preflight report.

To preview the dependency plan without connecting to SAS:

```bash
python run_sas_codes_or_files_in_ODA.py --file analysis.sas --macro-dir /path/to/my/Macros --dry-run
```

The Python CLI exposes the Perl runner's main option groups and aliases for
submission, persistent sessions, transfers, remote file management, SASPy
configuration, authentication, log classification, status monitoring, and
timeouts. Run `python run_sas_codes_or_files_in_ODA.py --help` for the full
option list and defaults. Repeat `--upload-file`, `--download-file`,
`--download-local-path`, `--delete-file`, `--delete-file-rgx`,
`--delete-directory-rgx`, and `--file-info` to process multiple items.
Calling the runner without arguments also prints this help instead of treating
the missing submission as an error.
Compatibility forms include `-c`, `-f`, `-m`, `-p`, `-s`, `-u`, `-d`, `-k`,
`-l`, `--check-saspy-connection-only`, `--no-html_info`, and
`--cleanup-empty-output-dir 0|1`. Literal backslashes are preserved by default.
Use `--decode-code-escapes` explicitly to expand `\n`, `\r\n`, `\r`, and `\t`
in a direct `--code` string for Perl compatibility; do not use this with Windows
paths or regex literals. Files and stdin are never decoded. Backend operations
use `--run-timeout-seconds`; multiple operations and startup/shutdown can add
elapsed time. After an operation times out, termination waits up to
`--run-timeout-grace-seconds` before forcing the owned process tree to stop.
Normal shutdown does not add this grace period. Negative timeout values fail
validation; use `--no-run-timeout` explicitly when needed.

### Track OnDemand file transfers

Both Python command names show a progress bar on standard error for uploads
and downloads of at least 10 MiB. Each line includes the filename, percentage
and byte count. The runner shows 100% after SASPy reports success and the
destination size matches. For a ZIP transfer, the bar measures the ZIP file.
Unpacking and checking the individual files follow the transfer.

The upload monitor reads the remote size through a temporary second ODA
connection. Downloads use the size of the local file. If the monitoring
connection is unavailable, the transfer can still finish without intermediate
percentages. Use `--no-transfer-progress` to disable monitoring. The `--json`
mode keeps it off by default. Add `--transfer-progress` alongside `--json`
to see progress while keeping standard output machine-readable.

See the [repeatable 160 MB test](../tests/README_large_oda.md).

If ODA credentials have not been configured, enter them privately:

```bash
python run_sas_codes_or_files_in_ODA.py --prompt-sas-oda-auth --check-saspy-connection-only
```

This saves an authinfo entry for the current user. Do not enter passwords in AI
chat or commit account files. `--check-saspy-connection-only` executes `PROC SETINIT`
against the chosen target; software detection alone does not verify SAS access.

To reuse WORK tables and macro definitions:

```bash
python run_sas_codes_or_files_in_ODA.py --open-html --session-id my_analysis --file prepare.sas
python run_sas_codes_or_files_in_ODA.py --open-html --session-id my_analysis --file plot.sas
python run_sas_codes_or_files_in_ODA.py --session-id my_analysis --kill-saspy-sessions
```

The session name implies persistence. Requests for one named session are
serialized. A wall-clock timeout terminates that runtime's backend/process tree;
user code is not automatically replayed. A later request starts a fresh session,
so WORK contents must be recreated.

For licensed local SAS, skip the ODA configurator and use an existing SASPy
profile or one of the tracked examples. Local Windows COM requires the SAS COM
components and `pywin32`, but no ODA account or Java encryption JARs:

```bash
python run_sas_codes_or_files_in_ODA.py --open-html --saspy-cfgname winlocal_com --saspy-cfgfile install/sascfg_windows_local_com.py --dir4local_sas_home ./local_sas_home --code 'proc print data=sashelp.class;run;'
```

Local Linux SAS can use `--saspy-cfgname linuxlocal --saspy-cfgfile
install/sascfg_linux_local.py` with `SASPY_LOCAL_SAS_PATH` pointing to its SAS
executable. These are separate execution targets; an ODA configuration does not
provide a local SAS license.

## Use the Python MCP server

```bash
python server.py
```

This is a stdio MCP server. A client starts it rather than a person typing SAS
requests into its terminal. A manual HTTP alternative is:

```bash
python server.py daemon --host 127.0.0.1 --port 8081
```

Its Streamable HTTP endpoint is `http://127.0.0.1:8081/mcp`. Both transports use
the official Python MCP SDK. Four tool names are retained: the SASPy runner,
its compatibility alias, the fresh local-SAS runner and its compatibility alias.
Long-running jobs return a PID. Poll the PID for `COMPLETE`, `FAILED` or `UNKNOWN`;
a missing completion record is never treated as success. Full logs remain local.

For a separate VS Code Copilot connection, add a new server in `.vscode/mcp.json`
using **absolute paths**, for example:

```json
{
  "servers": {
    "mcp4sas-python": {
      "type": "stdio",
      "command": "C:/your/project/MCP4SAS_Use_Python/.venv/Scripts/python.exe",
      "args": ["C:/your/project/server.py"]
    }
  }
}
```

Merge this server with existing entries rather than replacing the file. On
macOS/Linux, use the environment's `.venv/bin/python` path. Keep the assistant's
working directory at your SAS project. The existing 0.1.5 extension continues to
register the Perl runtime; this port does not silently replace that connection.

## Utilities and original scientific examples

```bash
python examples/poc/run_example.py --list
python examples/poc/run_example.py --case clustergram --dry-run
python examples/poc/run_example.py --case clustergram
python examples/poc/run_example.py --case gene_gtf
python examples/poc/run_example.py --case oncoprint
python examples/poc/run_example.py --case forest
python examples/poc/run_example.py --case multi_gwas_gtf
python tools/profile_sas_source.py --repeat 3 analysis.sas
python tools/subset_gtex_expression.py --input expression.tsv.gz --genes 'CD55 TP53' --output subset.tsv
python cleanup_mcp4sas_intermediates.py --directory . --older-than-hours 24
```

The PoC programs and datasets are the original repository examples. Output
validators independently check exported numerical values; inspect figure
appearance separately. The cleanup command previews by default. `--apply`
removes only inactive, age-eligible directories with a valid ownership marker.

## Compatibility and validation scope

- This includes the runtime/utilities port and Python counterparts for all 80
  root Perl test/catalog scripts. See [Python demos](../docs/PYTHON_DEMOS.md)
  for the matching commands and the [complete test report](../docs/COMPLETE_TEST_REPORT.md)
  for execution evidence. Developer-only corpus builders outside that scope
  remain identified in `PORT_INVENTORY.csv`.
- Python retains the public CLI operations, aliases, logs, source artifacts,
  persistent sessions, file operations and guarded directory-cleanup SAS code.
  Its internals are native Python APIs, not a line-for-line translation.
- Targeted macro loading is the Python default. Set
  `SAS_ODA_AUTOLOAD_MACROS=1` for the original load-all bootstrap. SAS macro
  functions do not trigger remote lookups.
- Code is preserved exactly; literal backslash-n characters are not implicitly
  converted into newlines. Use real newlines or `--code -` for standard input.
- The kill option closes only this Python session; it does not stop unrelated
  Perl/SASPy/Java processes. Result directories retain their reports and status
  records. Internal Perl worker flags are not public Python options.
- File-deletion filters use Python regular expressions and skip directory
  entries. Use the separately guarded directory-cleanup operation for folders.
  Advanced Perl-specific regex constructs are not implicitly translated.
- HTTP is SDK-managed Streamable HTTP, not Mojolicious. Keep it on loopback;
  this local code-execution server is not configured for public hosting.
- Exact source versions and reused Python/SAS assets are recorded in
  `SOURCE_PROVENANCE.json`. The original repository's licensing applies.

Run the offline tests with the configured Python:

```bash
python -m unittest discover -s MCP4SAS_Use_Python/tests -v
python tests/run_complete_suite.py --language python
```

They include frozen behavior captured from the original Perl modules, actual
Python backend subprocesses and real MCP clients over stdio and HTTP. These
offline checks do not require SAS credentials. Opt-in live checks and full
scientific example execution are separate:

```bash
python MCP4SAS_Use_Python/tests/run_live_validation.py --outdir MCP4SAS_Use_Python/test-results/my-validation --figures
```

Choose a new output directory. Complete submitted SAS, logs and results are
retained there and excluded from Git. See `VALIDATION.md` for observed results
and limitations; no scientific, platform or speed claim follows merely from
successful packaging.

The expanded [regression guide](../tests/README.md) covers native Python
counterparts beside the Perl tests, all 4,550 numerical SAS cases, the 590-case
MCP catalogs, cleanup checks and independent saved-evidence auditing. Structural
macro errors now leave a terminal failed status without opening SAS. Use
`--no-submission-preflight` only when deliberately testing actual SAS diagnostics.
Format and fileref naming hints remain advisory.

Filenames containing apostrophes use a safe one-member ZIP upload to avoid an
unsafe SASPy filename-quoting path. This safety path also applies when optional
multi-file archive batching is disabled. Deferred includes preserve SAS quote
escaping when local paths are rewritten to the uploaded locations.
