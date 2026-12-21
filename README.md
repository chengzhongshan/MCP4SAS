# MCP4SAS

**Run SAS from your AI assistant or terminal.** Ask Copilot or Codex to run
a saved `.sas` program, check the log, and show you the results. You can
also run the same program yourself with Perl or Python.

**For the quickest start, use the VS Code extension.** It downloads MCP4SAS
from GitHub, runs the installer, and starts the server for you.
You'll need a SAS OnDemand for Academics (SAS ODA) account or a licensed
copy of SAS on Windows or Linux.

1. [Download the VS Code extension](https://github.com/chengzhongshan/MCP4SAS/releases/download/vscode-v0.1.5/mcp4sas-0.1.5.vsix). In VS Code, open **Extensions → … → Install from VSIX…** and select the file.
2. Open an empty local folder. From **View → Command Palette**, run **MCP4SAS: Quick Setup** and choose **Install MCP4SAS for this computer**.
3. Choose your SAS connection and select Copilot, Codex, or both. For a new SAS ODA setup, [add the encryption files and sign in](#connect-in-vs-code).
4. Run **MCP4SAS: Test Selected SAS** from the Command Palette. It checks `SASHELP.CLASS`, a sample table that comes with SAS. Look for **19 ages, 0 missing, minimum 11, maximum 16**.

**Prefer a terminal?** [Install manually](#manual-installation) with the scripts
for Ubuntu, macOS, Windows with Cygwin, or Conda. You can also use
[Python in PowerShell](#windows-powershell-with-python) without Cygwin.

[VS Code walkthrough](#easiest-setup-vs-code-extension-for-copilot-and-codex) · [Run your first program](#first-sas-result) · [Choose a terminal](#quick-start) · [Explore examples](#scientific-proof-of-concept-and-runnable-examples) · [Get help](#troubleshooting)

## ▶ Watch the installation video

[**Install MCP4SAS in VS Code and run your first SAS program (12 min 57 sec)**](https://chengzhongshan.github.io/MCP4SAS/)

[![Play the MCP4SAS installation video](docs/installation/preview.png)](https://chengzhongshan.github.io/MCP4SAS/)

Follow the Windows setup, then watch Copilot and Codex each run a SAS program.
The video also covers macOS and Ubuntu, with commands for both Perl and Python.

[Play the MP4](https://chengzhongshan.github.io/MCP4SAS/installation.mp4) · [Download the video](https://github.com/chengzhongshan/MCP4SAS/releases/download/vscode-v0.1.5/MCP4SAS_Install_Perl_Python_AutoEnv_20261115.mp4) · [Watch offline](https://github.com/chengzhongshan/MCP4SAS/releases/download/vscode-v0.1.5/MCP4SAS_Installation_Perl_Python_AutoEnv_20261115.zip) · [Follow the written guide](integrations/vscode/README.md)

<p align="center">
  <a href="docs/architecture/mcp4sas-workflow.svg">
    <img width="100%" alt="How a request from an AI assistant or terminal reaches SAS and returns results through MCP4SAS" src="docs/architecture/mcp4sas-workflow.svg" />
  </a>
</p>

[How MCP4SAS runs your code](docs/architecture/README.md) · [Open the full-size diagram](docs/architecture/mcp4sas-workflow.svg)

<a id="first-sas-result"></a>

**Run your first SAS program.** After setup, refresh your assistant and
paste this request into **Copilot or Codex chat**.

> Use MCP4SAS to run PROC MEANS on Age in SASHELP.CLASS. Show me the count,
> missing values, minimum, maximum, and the path to the SAS log.

**From a terminal**, run the same analysis in the folder containing
`server.pl`. In VS Code, choose **MCP4SAS: Open MCP4SAS Runtime Terminal**.
After a manual installation, use [Cygwin, macOS Terminal, or Linux Bash](#quick-start)
with your SAS connection selected. You don't need to start an MCP server.

**Keep `--open-html` in the command you choose.** It opens the saved report
in your default browser. The **MCP4SAS Runtime** terminal in VS Code sets
`OPEN_RESULT=0`, so without the flag the report stays closed. If the command
in the **MCP4SAS** Output panel omits the flag, add it before `--code`.

```bash
perl run_sas_codes_or_files_in_ODA.pl --open-html \
  --code 'proc means data=sashelp.class n nmiss min max; var age; run;'
```

<details>
<summary>Python alternative</summary>

For [Windows PowerShell](#windows-powershell-with-python), use the command with
`$sasPython`. In Bash with your Python environment active, run this command.

```bash
python run_sas_codes_or_files_in_ODA.py --open-html \
  --code 'proc means data=sashelp.class n nmiss min max; var age; run;'
```

</details>

If the browser doesn't open, find `HTML output saved to` in the terminal
and open the `.html` file at that path. The **Age** table should look like this.

| N | N Miss | Minimum | Maximum |
| ---: | ---: | ---: | ---: |
| 19 | 0 | 11 | 16 |

## Scientific proof of concept and runnable examples

[Explore five illustrated analyses](docs/poc/README.md). Compare gene expression
across tissues, see where transcripts overlap, or plot effect estimates and
confidence intervals. You can also explore simulated mutations or see how
genome-wide association study (GWAS) results line up with nearby genes.

- [Proof of concept](docs/poc/proof-of-concept.md) · [Download the Word document](docs/poc/MCP4SAS_Proof_of_Concept_Nove_20_2026.docx?raw=1)
- [Illustrated appendix](docs/poc/use-case-appendix.md) · [Download the Word document](docs/poc/MCP4SAS_Use_Case_Appendix_Nov_20_2026.docx?raw=1)
- [Run the examples](examples/poc/README.md) · [Try the prompts in your assistant](examples/poc/PROMPTS.md)

<p align="center">
  <a href="docs/poc/use-case-appendix.md"><img width="100%" alt="Three SAS plots showing gene expression across tissues, simulated mutations by sample, and regional GWAS results with gene annotations" src="docs/poc/previews/homepage-figures.png" /></a>
</p>

[Gene expression heatmap](docs/poc/figures/appendix-1.png) · [Synthetic mutation oncoprint](docs/poc/figures/appendix-3.png) · [Regional GWAS plot](docs/poc/figures/appendix-5.png) · [Editable SVG](docs/poc/previews/homepage-figures.svg)

**Try a complete example.** In the same terminal, from the folder containing
`server.pl`, run `hello`. Use a connection that can keep a session open,
such as SAS ODA. The example prints five rows, saves all 19 rows to a CSV
file, and checks the result.

```bash
perl examples/poc/run_example.pl --case hello
```

<details>
<summary>Python alternative</summary>

```bash
python examples/poc/run_example.py --case hello
```

With [Windows PowerShell](#windows-powershell-with-python) and SAS ODA, run
`& $sasPython examples/poc/run_example.py --case hello`.

</details>

The `run_example` scripts collect files without opening a browser.
Open `files/hello.csv` in the new `SAS_Output_PoC_*` folder. Replace
`hello` with `forest` to draw a forest plot or `clustergram` to draw the
heatmap above. For a single Windows COM run, try the
[saved summary program](#run-sas-code-from-the-command-line) instead.
You can also [plot GTEx gene expression by tissue and sex](docs/GTEX_LARGE_DOWNLOAD_RECOVERY.md)
without downloading the full expression matrix, or [browse more SAS examples](examples/README.md).

## Supported SAS connections

In VS Code, click the SAS connection in the status bar. Choose where you
want your code to run, then select **Test SAS Now**. The extension remembers
your settings for each connection. Open a new terminal to use the same
connection at the command line.

SASPy connects MCP4SAS to SAS. A *profile* tells SASPy which connection to use.

| Where SAS runs | SASPy profile | What you need |
| --- | --- | --- |
| SAS OnDemand for Academics | `oda` | A SAS ODA account, internet access, Java, and [three SAS encryption files](#first-sas-oda-login) |
| Your Linux computer | `linuxlocal` | Licensed Linux SAS and Linux Python with SASPy for a direct STDIO connection |
| Your Windows computer, using Java | `winlocal` | SAS 9.4, Windows Python with SASPy, and Java for the IOM connection |
| Your Windows computer, using COM | `winlocal_com` | SAS 9.4, Windows Python with SASPy and `pywin32` |

The installers set up MCP4SAS and its supporting tools. For local runs,
install and license SAS first. Both command-line runners work with all four
profiles, even though their filenames end in `_in_ODA`.

## Quick start

| I want to… | Where to type | What to do |
| --- | --- | --- |
| Use VS Code | Copilot or Codex chat | Finish [Quick Setup](#easiest-setup-vs-code-extension-for-copilot-and-codex), then send the [sample request](#first-sas-result). |
| Run a program myself | One terminal in the MCP4SAS folder | Choose your SAS connection below. The command runs your code directly. |
| Set up an assistant manually | Two terminals or a terminal and a chat app | [Start the server](#run-the-mcp-server) in Terminal 1. Use Terminal 2 or your app for the assistant. |

**Open the right terminal.** Run the examples from the folder that contains
`server.pl` and `server.py`. If you just ran a manual installer, stay in that
folder.

- **VS Code** — Run **MCP4SAS: Open MCP4SAS Runtime Terminal** from the Command Palette. A new terminal uses the SAS connection shown in the status bar. If your scripts and project are in different folders, change to the scripts folder first.
- **Windows** — Open **Cygwin Terminal** for Perl. For native Python, follow the [PowerShell commands](#windows-powershell-with-python).
- **macOS or Linux** — Open **Terminal** and run `bash` for the commands below. If you used Conda, activate `mcp4sas` in that shell.

If your connection already works, [run the sample](#first-sas-result).
For a new Bash installation, choose [SAS ODA](#sas-oda), [local Linux SAS](#local-linux-sas),
or [local Windows SAS](#local-windows-sas-from-cygwin).

### SAS ODA

Complete the [first ODA login](#first-sas-oda-login) once. Then run these
commands in the same **Cygwin, macOS, or Linux terminal**.

```bash
export SASPY_CFGNAME=oda
export SAS_ODA_AUTOLOAD_MACROS=0
perl run_sas_codes_or_files_in_ODA.pl --open-html \
  --code 'proc means data=sashelp.class n nmiss min max; var age; run;'
```

<details>
<summary>Python alternative</summary>

In Bash with the [Python environment](MCP4SAS_Use_Python/README.md#install-in-a-separate-python-environment)
active, run the following commands.

```bash
export SASPY_CFGNAME=oda
export SAS_ODA_AUTOLOAD_MACROS=0
python run_sas_codes_or_files_in_ODA.py --open-html \
  --code 'proc means data=sashelp.class n nmiss min max; var age; run;'
```

</details>

The [age summary](#first-sas-result) should show 19 students, ages 11 to 16.
To see individual rows, try
[the `hello` example](#scientific-proof-of-concept-and-runnable-examples).

If your workplace blocks the connection, ask IT to allow outbound TCP port
`8591` to the SAS ODA servers in your region. [SAS connection settings](https://support.sas.com/ondemand/saspy.html)

### Local Linux SAS

In **Linux Bash**, set `SASPY_LOCAL_SAS_PATH` to your installed `sas` or
`sas_u8` executable. The [Linux installer](#ubuntu-or-linux) creates the
Python environment used below.

```bash
export PIPELINE_PYTHON_BIN="$PWD/.venv-pipeline/bin/python"
export SASPY_CFGFILE="$PWD/install/sascfg_linux_local.py"
export SASPY_CFGNAME=linuxlocal
export SASPY_LOCAL_SAS_PATH='/path/to/your/SASFoundation/9.4/sas'
export SAS_ODA_AUTOLOAD_MACROS=0
perl run_sas_codes_or_files_in_ODA.pl --open-html \
  --code 'proc means data=sashelp.class n nmiss min max; var age; run;'
```

Set `SASPY_LOCAL_SAS_ENCODING` if your installation uses a different character
encoding. The Linux profile has passed offline checks and still needs a live
test with licensed Linux SAS.

### Local Windows SAS from Cygwin

If you chose local SAS in VS Code, [run the sample in a new runtime terminal](#first-sas-result).
For a manual setup, open **Cygwin Terminal**. You'll need Windows SAS 9.4
and a Windows Python installation with SASPy and `pywin32`. Change the
first path if you installed Python outside the Anaconda folder below.

```bash
export PIPELINE_PYTHON_BIN="$(cygpath -m "$USERPROFILE/anaconda3/python.exe")"
export SASPY_CFGFILE="$(cygpath -m "$PWD/install/sascfg_windows_local_com.py")"
export SASPY_CFGNAME=winlocal_com
export SAS_ODA_AUTOLOAD_MACROS=0
# If needed, install dependencies into this native Windows Python first:
# "$PIPELINE_PYTHON_BIN" -m pip install saspy pywin32
perl run_sas_codes_or_files_in_ODA.pl --open-html \
  --code 'proc means data=sashelp.class n nmiss min max; var age; run;'
```

This COM connection runs one program at a time. For a persistent session,
use the [Windows Java IOM profile](#windows-sas-with-java) (`winlocal`).
Both Windows profiles can use your own macros.

<details>
<summary>Use a Windows macro library</summary>

Pass `--local-sas-macro-dir 'C:/SAS libraries/Macros'` or set
`SAS_LOCAL_MACRO_DIR`. In an MCP request, use `local_sas_macro_dir`.
MCP4SAS adds a usable folder to the SAS macro search path (`SASAUTOS`).
If the folder is missing or empty, it checks the SAS home cache and may
download the library from GitHub. Start a new session after switching
libraries so SAS loads the new definitions.

</details>

### Files, saved data and persistent sessions

**Keep a file after SAS closes.** With a local Windows or Linux profile
selected, try the following command in **Cygwin Terminal or Linux Bash**.
It saves five rows as `class.sas7bdat` in `local_sas_home` and prints them.
The option `--dir4local_sas_home` makes `~` refer to that folder in file
commands and quoted SAS paths.

```bash
perl run_sas_codes_or_files_in_ODA.pl --open-html \
  --code 'libname saved "~"; data saved.class; set sashelp.class(obs=5); run; proc print data=saved.class; run;' \
  --dir4local_sas_home ./local_sas_home \
  --run-timeout-seconds 120
```

To try a file transfer, put `example.csv` in the project folder.
These commands list the SAS home folder, copy the file there, and bring it
back as `example.downloaded.csv`.

```bash
perl run_sas_codes_or_files_in_ODA.pl --dir4local_sas_home ./local_sas_home \
  --dir4listing '~'
perl run_sas_codes_or_files_in_ODA.pl --dir4local_sas_home ./local_sas_home \
  --upload-file example.csv
perl run_sas_codes_or_files_in_ODA.pl --dir4local_sas_home ./local_sas_home \
  --download-file '~/example.csv' --download-local-path ./example.downloaded.csv
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py --dir4local_sas_home ./local_sas_home \
  --dir4listing '~'
python run_sas_codes_or_files_in_ODA.py --dir4local_sas_home ./local_sas_home \
  --upload-file example.csv
python run_sas_codes_or_files_in_ODA.py --dir4local_sas_home ./local_sas_home \
  --download-file '~/example.csv' --download-local-path ./example.downloaded.csv
```

</details>

**Keep a table between commands.** A persistent session lets the second
command print the temporary `WORK.A` table created by the first. Use the same
runner, SAS profile, and session name for both commands. This works with
`oda`, `linuxlocal`, and `winlocal`.

```bash
perl run_sas_codes_or_files_in_ODA.pl --open-html \
  --code 'data a; set sashelp.class(obs=5); run;' \
  --persistent --session-id demo --run-timeout-seconds 120
perl run_sas_codes_or_files_in_ODA.pl --open-html \
  --code 'proc print data=work.a; run;' \
  --persistent --session-id demo --run-timeout-seconds 120
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py --open-html \
  --code 'data a; set sashelp.class(obs=5); run;' \
  --persistent --session-id demo --run-timeout-seconds 120
python run_sas_codes_or_files_in_ODA.py --open-html \
  --code 'proc print data=work.a; run;' \
  --persistent --session-id demo --run-timeout-seconds 120
```

</details>

A step that only creates a table may produce just a log. When you close
the session, SAS clears `WORK`. [Learn how to save tables permanently](docs/LOCAL_SAS_HOME.md).

**Connect an assistant.** For a manual connection, keep the terminal
with your SAS settings open and [start the server there](#run-the-mcp-server).
To use the same local folder for file operations, set `SAS_LOCAL_HOME_DIR`
to its absolute path before starting the server. In Cygwin,
`cygpath -am ./local_sas_home` gives you the Windows path.

## Included tools

| I want to… | Use |
| --- | --- |
| Connect an AI assistant to SAS | `server.pl` or `server.py` |
| Run code or a saved SAS file from a terminal | `run_sas_codes_or_files_in_ODA.pl` or `run_sas_codes_or_files_in_ODA.py` |
| Run a local SAS batch job directly | `RunLocalSASDirectly.sh` on Linux or Windows with Cygwin |
| Load a library of SAS macros on ODA | [Macro loading options](#sas-macro-loading) |

Use `--help` with either runner to see its options. [Python commands and examples](docs/PYTHON_DEMOS.md) · [Perl and Python options](docs/RUNNER_CLI_PARITY.md)

## Easiest setup (VS Code extension for Copilot and Codex)

Use VS Code 1.102 or later on Windows, macOS, or Ubuntu/Debian. Quick Setup
downloads the scripts and configures the Model Context Protocol (MCP)
connection for your assistant. You can skip the Git commands and manual
server configuration.

**1. Install the extension.** [Download mcp4sas-0.1.5.vsix](https://github.com/chengzhongshan/MCP4SAS/releases/download/vscode-v0.1.5/mcp4sas-0.1.5.vsix).
In VS Code, open **Extensions**, click **…**, choose **Install from VSIX…**,
and select the downloaded file.

**2. Pick a folder.** Use **File → Open Folder** to open a local folder
where you can save files. For a new installation, start with an empty folder
called `MCP4SAS`. Quick Setup puts the scripts directly in that folder.

**3. Run Quick Setup.** Open the Command Palette with **Ctrl+Shift+P**
(**Cmd+Shift+P** on macOS). Run **MCP4SAS: Quick Setup** and choose one
option.

- **Install MCP4SAS for this computer** downloads the scripts and runs the right installer. On Windows, accept **Install Cygwin for me** if prompted and follow the Java prompts. Keep the installer terminal open.
- **Use my existing MCP4SAS installation** lets you select the folder containing `server.pl`, your Perl executable, and the project you want to work in.

<a id="connect-in-vs-code"></a>

**4. Connect to SAS.** If setup finds SAS on your computer, it offers
a choice. Otherwise, it selects SAS ODA. Select **GitHub Copilot**,
**OpenAI Codex**, or both when asked.

- **SAS OnDemand for Academics**
  1. If the encryption files are already installed, skip to step 3. Otherwise, [download them from SAS](https://support.sas.com/downloads/package.htm?pid=2494) with your SAS Profile.
  2. In the Command Palette, run **MCP4SAS: Configure SAS Encryption JARs** and select the ZIP or extracted folder.
  3. Run **MCP4SAS: Configure SAS ODA Login** and enter your credentials in the private terminal.
- **SAS installed on this computer** — Choose your licensed Windows or Linux installation. You can skip the ODA login.

**5. Check the result.** Run **MCP4SAS: Test Selected SAS**. It runs SAS
even before you open a chat. Look for **SAS execution verified** and the
age range **11 to 16**. Open **View → Output** and select **MCP4SAS** for
the path to the report and log.

Refresh your assistant, allow MCP4SAS when prompted, and run
**MCP4SAS: Check Connection** to see which tools are available.
Then paste the [sample request](#first-sas-result) into Copilot or Codex chat.

<details>
<summary>Install the extension from an existing MCP4SAS folder</summary>

On Windows, double-click `install/install_vscode_extension.cmd`. On macOS or
Linux, run `bash install/install_vscode_extension.sh`. Both scripts download
the extension from GitHub, verify the file, and install it with the `code`
command. If that command is unavailable, use **Install from VSIX…** above.

</details>

These steps use a local project folder. For SSH, WSL, or containers, see
the [VS Code setup guide](integrations/vscode/README.md).

<a id="automatic-local-dependencies-in-the-editor"></a>

### How the editor finds your macros and files

If your program calls `%my_macro`, save its definition as `Macros/my_macro.sas`
inside the open project. MCP4SAS looks there for macros, resolves relative
paths from the project folder, and sends the files it finds to SAS as needed.

Save your changes before running the program. If your code builds a filename
at run time, supply the file explicitly. The extension starts with
`SAS_ODA_AUTOLOAD_MACROS=0`. See [SAS macro loading](#sas-macro-loading) to
use an existing library on ODA.

## Manual installation

Choose one method. Each works without VS Code or an AI assistant.

| System | Terminal | Installation guide |
| --- | --- | --- |
| Ubuntu or Debian | Terminal | [Linux installer](#ubuntu-or-linux) |
| An Intel or Apple silicon Mac | Terminal | [macOS installer](#macos) |
| Windows with Perl | Cygwin Terminal | [Cygwin installer](#windows-with-cygwin) |
| Windows with Python | PowerShell | [Native Python setup](#windows-powershell-with-python) |
| Conda on Linux, macOS, or WSL | Bash with Conda available | [Conda installer](#conda) |
| Python on Linux or macOS | Terminal | [Python environment setup](MCP4SAS_Use_Python/README.md#install-in-a-separate-python-environment) |

Start in a folder where you can save files. The first command uses Git to
download MCP4SAS. If you have a copy already, start in the folder containing
`server.pl` and skip the download and folder change.
Allow extra time for Windows and Intel Macs on the first installation.

When a Bash installer prints `MCP4SAS installation completed`, follow the
link below your commands to connect to SAS and run the sample.

### Ubuntu or Linux

Open **Terminal** on Ubuntu or Debian. If Git is missing, run
`sudo apt-get update` and then `sudo apt-get install git`. The installer may
ask for your password to install system packages. For other distributions,
try [Conda](#conda).

```bash
git clone https://github.com/chengzhongshan/MCP4SAS.git
cd MCP4SAS
bash install/install_ubuntu.sh
```

Next, stay in this terminal for your [first ODA login](#first-sas-oda-login)
or [run the sample with local Linux SAS](#local-linux-sas).

<details>
<summary>Already have all the system packages?</summary>

Use this command in place of `bash install/install_ubuntu.sh` to skip the
`apt` step.

```bash
MCP4SAS_SKIP_APT=1 bash install/install_ubuntu.sh
```

</details>

### macOS

Open **Terminal**. If Git asks for the Xcode Command Line Tools, finish
installing them and retry the command.

```bash
git clone https://github.com/chengzhongshan/MCP4SAS.git
cd MCP4SAS
bash install/install_macos.sh
```

The installer uses Python 3.10 or later. On Apple silicon and Intel Macs, it
can install Python from python.org if needed. It also looks for Java and can
install Eclipse Temurin 17 through Homebrew.

Next, [sign in to SAS ODA](#first-sas-oda-login) from the same terminal.

### Windows with Cygwin

Open **Cygwin Terminal** for these Bash commands. Install Git through
Cygwin Setup if it's missing. For SAS ODA, you'll also need Java. The
[VS Code extension](#easiest-setup-vs-code-extension-for-copilot-and-codex)
can set up both Cygwin and Java. For PowerShell, choose the
[Python edition](#windows-powershell-with-python).

```bash
git clone https://github.com/chengzhongshan/MCP4SAS.git
cd MCP4SAS
bash install/install_cygwin.sh
```

Next, stay in Cygwin for your [first ODA login](#first-sas-oda-login)
or [run the sample with local Windows SAS](#local-windows-sas-from-cygwin).

If the installer lists missing packages, use **MCP4SAS: Quick Setup** in
VS Code. To add them manually, close Cygwin programs and run Cygwin Setup
from Windows. Then reopen the terminal and rerun the installer.

<details>
<summary>Use your organization's certificate or skip the Cygwin package check</summary>

If your organization inspects HTTPS traffic, Quick Setup can use certificates
that Windows already trusts. For manual setup, point `MCP4SAS_CA_BUNDLE`
to a nonempty PEM file supplied by your administrator.

```bash
export MCP4SAS_CA_BUNDLE="$HOME/institution-ca-bundle.pem"
bash install/install_cygwin.sh
```

If you've already checked the required Cygwin packages, you can skip that step.

```bash
MCP4SAS_SKIP_CYGWIN_SETUP=1 bash install/install_cygwin.sh
```

</details>

### Conda

Use a **Bash terminal with Conda available** on Linux, macOS, or WSL.
The installer creates an environment named `mcp4sas`. Activate it in each
new terminal where you want to use this installation.

```bash
git clone https://github.com/chengzhongshan/MCP4SAS.git
cd MCP4SAS
bash install/install_conda.sh
conda activate mcp4sas
```

Next, [sign in to SAS ODA](#first-sas-oda-login) or choose
[local Linux SAS](#local-linux-sas) if SAS is installed in that Linux environment.

<details>
<summary>Choose a different environment name</summary>

Use these commands instead of the last two above.

```bash
MCP4SAS_CONDA_ENV=my_sas_env bash install/install_conda.sh
conda activate my_sas_env
```

</details>

<details>
<summary>Check a Bash installation again</summary>

From the MCP4SAS folder in the same terminal, run the check by itself.

```bash
bash install/check_mcp4sas_install.sh
```

[GitHub installation checks](https://github.com/chengzhongshan/MCP4SAS/actions/workflows/installation.yml)
cover Ubuntu, Apple silicon and Intel Macs, Windows with Cygwin, and Conda.
They check the setup without signing in to SAS.

</details>

### Windows PowerShell with Python

Open a new **PowerShell** window with Git and Python 3.10 or later
installed. This route works without Perl or Cygwin. Keep this window open
so you can reuse `$sasPython` in the next steps.

```powershell
git clone https://github.com/chengzhongshan/MCP4SAS.git
Set-Location MCP4SAS
py -3 -m venv MCP4SAS_Use_Python/.venv
$sasPython = ".\MCP4SAS_Use_Python\.venv\Scripts\python.exe"
& $sasPython -m pip install -r MCP4SAS_Use_Python/requirements.txt
```

If Windows can't find `py`, use `python` in its place with Python 3.10
or later, omitting `-3`. Then choose **one** connection below.

**Option A — Local SAS 9.4** uses the Windows COM profile.

```powershell
$env:SASPY_CFGNAME = "winlocal_com"
$env:SASPY_CFGFILE = (Resolve-Path .\install\sascfg_windows_local_com.py).Path
```

**Option B — SAS ODA** requires Java. Extract the
[three encryption files from SAS](https://support.sas.com/downloads/package.htm?pid=2494)
into `sas-iom-encryption-jars` under your Windows home folder. Change the
path below if needed. Enter your credentials at the prompt.

```powershell
$env:SASPY_CFGNAME = "oda"
& $sasPython MCP4SAS_Use_Python/install.py --jars-dir "$HOME\sas-iom-encryption-jars"
$env:SASPY_CFGFILE = (Resolve-Path .\MCP4SAS_Use_Python\.saspy-config\sascfg_personal.py).Path
& $sasPython run_sas_codes_or_files_in_ODA.py --prompt-sas-oda-auth --check-sas-oda-login-only
```

**Run the sample** in the same window with either connection.

```powershell
& $sasPython run_sas_codes_or_files_in_ODA.py --open-html --code 'proc means data=sashelp.class n nmiss min max; var age; run;'
```

The report should show [19 students with ages from 11 to 16](#first-sas-result).
PowerShell also prints the path to the saved report. To run a saved program
and open its results, try this command.

```powershell
& $sasPython run_sas_codes_or_files_in_ODA.py --open-html --file examples/basic_summary.sas
```

Next time, open PowerShell in the MCP4SAS folder and repeat only the lines
that set `$sasPython`, `$env:SASPY_CFGNAME`, and `$env:SASPY_CFGFILE`
for your connection. Then run the sample or your own program.
[More Python setup options](MCP4SAS_Use_Python/README.md)

## Requirements

- **SAS access.** Use a SAS ODA account, a licensed local installation, or a licensed remote SAS IOM server.
- **Perl edition.** The installers set up Perl modules in `local/perl5` and a Python environment in `.venv-pipeline`. The runner uses Perl 5 and Python 3.8 or later.
- **Python edition.** Use Python 3.10 or later. You can run it directly in Windows PowerShell. [Python setup guide](MCP4SAS_Use_Python/README.md)
- **Java.** SAS ODA and other IOM connections use Java. For SAS ODA, you also need internet access and the [SAS encryption files](#first-sas-oda-login).

## Configure SASPy target

MCP4SAS uses `oda` by default. To run SAS elsewhere, choose a [profile](#supported-sas-connections)
with `SASPY_CFGNAME` or `--saspy-cfgname`. If your chosen connection fails,
MCP4SAS reports the error and keeps your selection.

**Set up a configuration file.** From the MCP4SAS folder, run the following
command to create `sascfg_personal.py` if you don't already have one.

```bash
bash install/install_saspy_config.sh
```

<details>
<summary>Replace the project configuration or select another file</summary>

To replace the project's `sascfg_personal.py` with the
[starter template](install/sascfg_personal.template.py), back up any edits
you want to keep, then run this command.

```bash
MCP4SAS_OVERWRITE_SASPY_CONFIG=1 bash install/install_saspy_config.sh
```

To use a file in your home folder for a single connection check, pass its
path with `--saspy-cfgfile`.

```bash
./run_sas_codes_or_files_in_ODA.pl \
  --saspy-cfgfile ~/sascfg_personal.py \
  --saspy-cfgname oda \
  --check-sas-oda-login-only
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py \
  --saspy-cfgfile ~/sascfg_personal.py \
  --saspy-cfgname oda \
  --check-sas-oda-login-only
```

</details>

</details>

**Check SAS ODA**

```bash
SASPY_CFGNAME=oda ./run_sas_codes_or_files_in_ODA.pl --check-sas-oda-login-only
```

<details>
<summary>Python alternative</summary>

```bash
SASPY_CFGNAME=oda python run_sas_codes_or_files_in_ODA.py --check-sas-oda-login-only
```

</details>

**Check local Linux SAS**

Replace the example path with the location of your `sas` or `sas_u8` executable.

```bash
SASPY_CFGNAME=linuxlocal \
SASPY_LOCAL_SAS_PATH=/opt/sasinside/SASHome/SASFoundation/9.4/bin/sas_u8 \
./run_sas_codes_or_files_in_ODA.pl --check-saspy-connection-only
```

<details>
<summary>Python alternative</summary>

```bash
SASPY_CFGNAME=linuxlocal \
SASPY_LOCAL_SAS_PATH=/opt/sasinside/SASHome/SASFoundation/9.4/bin/sas_u8 \
python run_sas_codes_or_files_in_ODA.py --check-saspy-connection-only
```

</details>

<a id="windows-sas-with-java"></a>

**Connect to Windows SAS through Java (IOM)**

Open Cygwin and change the paths below to your Windows Python executable and
SASPy configuration file. Your file needs a `winlocal` profile. You can start
with the [included configuration](install/sascfg_personal.template.py).

```bash
export PIPELINE_PYTHON_BIN="$(cygpath -m "$USERPROFILE/anaconda3/python.exe")"
export SASPY_CFGFILE="$(cygpath -m "$USERPROFILE/sascfg_winlocal_sasjava.py")"
export SASPY_CFGNAME=winlocal
export SAS_ODA_AUTOLOAD_MACROS=0
perl run_sas_codes_or_files_in_ODA.pl --check-saspy-connection-only

perl run_sas_codes_or_files_in_ODA.pl --open-html \
  --code 'proc print data=sashelp.class(obs=5); run;' \
  --output-prefix "SAS_Output_RandID_winlocal_$(date +%Y%m%d_%H%M%S)"
```

<details>
<summary>Choose a different Java installation on Windows</summary>

The supplied profile looks for the 64-bit Java installed with SAS. To choose
another version, set `SASPY_JAVA_WIN` to a Windows path.

```bash
SASPY_JAVA_WIN='C:/Program Files/Java/jdk-11/bin/java.exe' \
perl run_sas_codes_or_files_in_ODA.pl --saspy-cfgfile sascfg_personal.py \
  --check-saspy-connection-only
```

<details>
<summary>Python alternative</summary>

```bash
SASPY_JAVA_WIN='C:/Program Files/Java/jdk-11/bin/java.exe' \
python run_sas_codes_or_files_in_ODA.py --saspy-cfgfile sascfg_personal.py \
  --check-saspy-connection-only
```

</details>

If SAS is installed in a custom location, set `SASPY_SSPI_PATH` to the folder
containing its Windows authentication libraries, usually `core/sasext`.
[Windows IOM and SSPI setup](docs/WINDOWS_LOCAL_IOM_SSPI.md)

</details>

**Remote SAS server.** If your organization provides a licensed IOM server,
use `iomlinux` or `iomwin`. Ask your administrator for the host, port, and
authentication key to set in `SASPY_IOMHOST`, `SASPY_IOMPORT`, and `SASPY_IOM_AUTHKEY`.

## Direct local SAS without SASPy

Use `run_local_sas_without_saspy` to start a fresh copy of SAS for each job.
Submit related steps together. When the job ends, SAS clears its temporary
tables, macro variables, and library assignments. MCP4SAS keeps the log and
any HTML output.

**Perl server.** Set the path to SAS using the example for your computer.

Linux

```bash
export MCP4SAS_LOCAL_SAS_EXE='/opt/sasinside/SASHome/SASFoundation/9.4/bin/sas_u8'
```

Windows from Cygwin or MSYS

```bash
export MCP4SAS_WINDOWS_SAS_EXE='/cygdrive/c/Program Files/SASHome/SASFoundation/9.4/sas.exe'
```

Start the server with the direct SAS tools enabled.

```bash
MCP4SAS_ENABLE_DIRECT_SAS_TOOLS=1 perl server.pl daemon -m production -l http://127.0.0.1:8080
```

You can also pass `local_sas_exe` and `local_sas_platform` (`linux` or
`windows`) in the tool call.

<details>
<summary>Python alternative</summary>

The Python server includes the direct tool by default. Pass the absolute
path to SAS as `sas_executable` or set `SASPY_LOCAL_SAS_PATH` before starting
the server.

```bash
python server.py daemon --host 127.0.0.1 --port 8081
```

</details>

To reuse a `WORK` table across submissions, choose [a persistent SASPy session](#files-saved-data-and-persistent-sessions)
with `linuxlocal` or `winlocal`.

## Use with Vagrant

If you have Vagrant and VirtualBox installed, you can try MCP4SAS in an
Ubuntu virtual machine. In your **host terminal**, start the machine and
sign in.

```bash
git clone https://github.com/chengzhongshan/MCP4SAS.git
cd MCP4SAS
vagrant up
vagrant ssh
```

At the **Ubuntu prompt inside the virtual machine**, run the installer.

```bash
cd /vagrant
bash install/install_ubuntu.sh
```

Stay in that Ubuntu session for the ODA steps below.

## First SAS ODA login

Use these steps after a **manual Bash installation**. Stay in the MCP4SAS
folder in Cygwin, macOS Terminal, or Linux Bash. For a guided installation,
use [VS Code's login commands](#easiest-setup-vs-code-extension-for-copilot-and-codex).
For native Windows Python, use the [PowerShell instructions](#windows-powershell-with-python).

**1. Locate the three SAS encryption files.** If your SASPy installation
already has them, go to step 3. Otherwise, sign in with your SAS Profile
and [download the files from SAS](https://support.sas.com/downloads/package.htm?pid=2494).
Extract all three into the same folder.

```text
sas.rutil.jar
sas.rutil.nls.jar
sastpj.rutil.jar
```

**2. Tell MCP4SAS where to find them.** Replace the example folder with
the folder that directly contains all three files. Keep the files there
after setup.

```bash
MCP4SAS_SASPY_IOM_DIR="$HOME/sas-iom-encryption-jars" \
bash install/install_saspy_iom_jars.sh
```

<details>
<summary>Set the folder during a new installation</summary>

For example, on Ubuntu you can set the folder before running the installer.

```bash
export MCP4SAS_SASPY_IOM_DIR="$HOME/sas-iom-encryption-jars"
bash install/install_ubuntu.sh
```

</details>

**3. Sign in from your terminal.** Enter your account and password at the
prompts. This saves your login in SASPy's private `authinfo` file and
runs `PROC SETINIT` to check the connection.

```bash
perl run_sas_codes_or_files_in_ODA.pl --prompt-sas-oda-auth --check-sas-oda-login-only
```

<details>
<summary>Python alternative for macOS and Linux</summary>

If you chose the [separate Python installation](MCP4SAS_Use_Python/README.md#install-in-a-separate-python-environment),
use its configuration script in place of the Bash helper in step 2. Adjust
the folder to match the location of your SAS files.

```bash
source MCP4SAS_Use_Python/.venv/bin/activate
python MCP4SAS_Use_Python/install.py --jars-dir "$HOME/sas-iom-encryption-jars"
python run_sas_codes_or_files_in_ODA.py --prompt-sas-oda-auth --check-sas-oda-login-only
```

</details>

After a successful check, [run the age summary](#sas-oda) in the same terminal.
For details about the encryption files, see the
[SASPy connection guide](https://sassoftware.github.io/saspy/configuration.html#sas-iom-client-encryption-jars).

## Run SAS code from the command line

Use the **same terminal** where you selected your SAS connection. These
commands run SAS directly from the MCP4SAS folder. In PowerShell, follow
the [Windows Python example](#windows-powershell-with-python).

**Open the report in your browser.** The Perl and Python examples use
`--open-html` so you can see the results as soon as SAS finishes. Without
the flag, your terminal's `OPEN_RESULT` setting controls whether the report
opens. For a batch job or an SSH session, use `--no-open-html` to save the
report for later.

A program that only creates a table may return just a log. Python's `--json`
mode keeps the browser closed.

**Run a few lines.** In Bash, use `--code` to print the first five rows of
`SASHELP.CLASS` and open the report.

```bash
perl run_sas_codes_or_files_in_ODA.pl --open-html \
  --code 'proc print data=sashelp.class(obs=5); run;'
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py --open-html \
  --code 'proc print data=sashelp.class(obs=5); run;'
```

</details>

**Run a saved program.** The included [sample program](examples/basic_summary.sas)
calculates the average age, height, and weight of the students in
`SASHELP.CLASS`. To run your own program, replace the sample path with
yours. Put quotes around paths that contain spaces.

```bash
perl run_sas_codes_or_files_in_ODA.pl --open-html --file examples/basic_summary.sas
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py --open-html --file examples/basic_summary.sas
```

</details>

For a sequence of commands that share temporary tables, use
[a persistent session](#files-saved-data-and-persistent-sessions).

<details>
<summary>Send code from another command</summary>

Use `--code -` to read SAS statements from standard input. This example creates
a table with two values, 10 and 20, and prints it.

```bash
printf '%s\n' \
  'data a;' \
  'input a @@;' \
  'datalines;' \
  '10 20' \
  ';' \
  'run;' \
  'proc print data=a;' \
  'run;' |
./run_sas_codes_or_files_in_ODA.pl --open-html \
  --code - \
  --persistent \
  --session-id demo
```

<details>
<summary>Python alternative</summary>

```bash
printf '%s\n' \
  'data a;' \
  'input a @@;' \
  'datalines;' \
  '10 20' \
  ';' \
  'run;' \
  'proc print data=a;' \
  'run;' |
python run_sas_codes_or_files_in_ODA.py --open-html \
  --code - \
  --persistent \
  --session-id demo
```

</details>

</details>

<details>
<summary>Give a long analysis more time</summary>

For a two-hour limit, use `--run-timeout-seconds 7200`. Perl applies the
limit to the whole run. Python applies it to each operation. To remove the
runner's time limit, use `--no-run-timeout`.

```bash
./run_sas_codes_or_files_in_ODA.pl --open-html \
  --file long_job.sas \
  --run-timeout-seconds 7200 \
  --persistent \
  --session-id long_job
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py --open-html \
  --file long_job.sas \
  --run-timeout-seconds 7200 \
  --persistent \
  --session-id long_job
```

</details>

</details>

## Upload, download, delete, and list ODA files

Select the [ODA profile](#sas-oda). Try these steps with a small file called
`local.csv` in the MCP4SAS folder. If ODA already has a file with that name,
choose a new name and use it throughout. Keep the quotes around `'~'` and
`'~/local.csv'` so Bash leaves the paths for SAS ODA to interpret.

**1. Upload the file to your ODA home folder.**

```bash
./run_sas_codes_or_files_in_ODA.pl \
  --upload-file local.csv \
  --persistent \
  --session-id demo
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py \
  --upload-file local.csv \
  --persistent \
  --session-id demo
```

</details>

**2. Check the upload.** List your home folder, then check the file size and
modification time.

```bash
perl run_sas_codes_or_files_in_ODA.pl --dir4listing '~' --persistent --session-id demo
perl run_sas_codes_or_files_in_ODA.pl --file-info '~/local.csv' --persistent --session-id demo
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py --dir4listing '~' --persistent --session-id demo
python run_sas_codes_or_files_in_ODA.py --file-info '~/local.csv' --persistent --session-id demo
```

</details>

**3. Download a copy.** Compare `downloaded.csv` with the original on your
computer.

```bash
./run_sas_codes_or_files_in_ODA.pl \
  --download-file '~/local.csv' \
  --download-local-path ./downloaded.csv \
  --persistent \
  --session-id demo
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py \
  --download-file '~/local.csv' \
  --download-local-path ./downloaded.csv \
  --persistent \
  --session-id demo
```

</details>

<details>
<summary>Optional cleanup — delete the copy on ODA</summary>

Check the filename first. This deletes `~/local.csv` on ODA and leaves both
local copies in place.

```bash
./run_sas_codes_or_files_in_ODA.pl \
  --delete-file '~/local.csv' \
  --persistent \
  --session-id demo
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py \
  --delete-file '~/local.csv' \
  --persistent \
  --session-id demo
```

</details>

</details>

For OnDemand transfers of 10 MiB or more, the Python commands show a
percentage and byte count in the terminal. Large uploads use a temporary
second SAS connection to check the remote size. Add `--no-transfer-progress`
to skip the display and monitoring connection. See the
[large-file test](tests/README_large_oda.md) to repeat the 160 MB check.

MCP4SAS bundles two or more files into a ZIP archive for transfer. Use
`--no-archive-transfers` to send them separately. If the remote file has
the same size and timestamp, MCP4SAS skips the upload. Use
`--no-skip-upload-if-same` to replace it.

**Deleting by pattern?** In Perl, `--delete-file-rgx` can also delete matching
folders and everything inside them. Python skips folders with that option.
Use `--delete-file` for a single file or preview folders as shown below.

### Delete ODA directories by regular expression

**Preview first.** This example lists folders directly inside your ODA home
folder whose names start with `tmp_`. It leaves the folders and their files
in place.

```bash
perl run_sas_codes_or_files_in_ODA.pl \
  --delete-dir '~' --delete-directory-rgx '^tmp_.*$' \
  --delete-directory-dry-run --persistent --session-id cleanup
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py \
  --delete-dir '~' --delete-directory-rgx '^tmp_.*$' \
  --delete-directory-dry-run --persistent --session-id cleanup
```

</details>

<details>
<summary>Delete the matching folders and all their contents</summary>

Review the preview before removing `--delete-directory-dry-run`. Run this
step separately from any SAS program. It requires
`~/Macros/Del_Dir_Recursive.sas` on ODA. If MCP4SAS reports an existing
`_DELETE_` folder or a cleanup lock, check whether another cleanup is running.

```bash
perl run_sas_codes_or_files_in_ODA.pl \
  --delete-dir '~' --delete-directory-rgx '^tmp_.*$' \
  --persistent --session-id cleanup
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py \
  --delete-dir '~' --delete-directory-rgx '^tmp_.*$' \
  --persistent --session-id cleanup
```

</details>

</details>

<details>
<summary>Preview the same folders from an MCP client</summary>

Send these arguments to `run_sas_codes_or_files_in_ODA`. Change
`delete_directory_dry_run` to `false` only when you're ready to delete the
matching folders.

```json
{
  "delete_directory_rgx": "^tmp_.*$",
  "delete_dir": "~",
  "delete_directory_dry_run": true,
  "persistent": "true",
  "session_id": "cleanup"
}
```

</details>

## SAS macro loading

If a program calls `%report`, SAS needs the definition of that macro. It may
also need other macros that `%report` calls. Choose how MCP4SAS finds them on
SAS ODA.

| Your program | Which mode to use | What happens |
| --- | --- | --- |
| Calls a few macros by name | `targeted` | MCP4SAS looks up the named macros and adds a readable `~/Macros` folder to the SAS search path. SAS can load other macros as it needs them. |
| Builds macro names at run time or uses older files with mixed-case names | `full` | MCP4SAS loads the library in `~/Macros` before running your program. A persistent session can reuse that work. |
| Sets up its own macro library | `none` | Both Perl and Python leave macro loading to your SAS program. Explicit `%include` statements still work. |

For one run, add `--oda-macro-loading full` to your command or
`"oda_macro_loading": "full"` to your MCP request. To use full loading across
runs, set `SAS_ODA_AUTOLOAD_MACROS=1`. A choice for a single run takes priority.
Start a new session after editing macros that SAS has already loaded.

**Name files for Linux.** Save `%report` in `report.sas` so SAS can load
it automatically. MCP4SAS can find a directly requested macro with different
capitalization, but Linux SAS can still miss a helper called inside it.
If a helper lives in a file with a different name, use `%include` with the
exact path or choose `full`.

<details>
<summary>Browse macro source and examples</summary>

Use `%macroparas` to read matching macros and their demos without running the
demos. This example searches your library for `GTEx` and opens an HTML report.

```bash
./run_sas_codes_or_files_in_ODA.pl --open-html --code '%macroparas(macrorgx=GTEx);' --persistent --session-id mc
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py --open-html --code '%macroparas(macrorgx=GTEx);' --persistent --session-id python_catalog
```

</details>

[Search and copy macro source](docs/MACROPARAS_SOURCE_VIEWER.md)

</details>

## Run the MCP server

Use this section to connect an assistant **manually**. The VS Code extension
starts its own server, and the [command-line examples](#run-sas-code-from-the-command-line)
can run on their own.

**Terminal 1 — start one server.** Stay in the MCP4SAS folder in the
terminal where you [ran the sample](#quick-start) so the server inherits
your SAS settings.

**Perl in Cygwin Terminal, macOS Terminal, or Linux Bash**

```bash
perl server.pl daemon -m production -l http://127.0.0.1:8080
```

<details>
<summary>Python in Windows PowerShell, macOS Terminal, or Linux Bash</summary>

Use the [Python edition](MCP4SAS_Use_Python/README.md#install-in-a-separate-python-environment)
for the Python server. It includes the MCP package that the server needs.

In **PowerShell**, use the environment from the
[Windows installation](#windows-powershell-with-python).

```powershell
$sasPython = ".\MCP4SAS_Use_Python\.venv\Scripts\python.exe"
& $sasPython server.py daemon --host 127.0.0.1 --port 8081
```

In **macOS Terminal or Linux Bash**, activate the environment first.

```bash
source MCP4SAS_Use_Python/.venv/bin/activate
python server.py daemon --host 127.0.0.1 --port 8081
```

</details>

**Terminal 2 or your chat app — connect your assistant.** Leave Terminal 1
running. Open a second terminal for [Codex](#codex) or [Gemini CLI](#gemini-cli),
or enter the matching address in your [chat app](#other-mcp-clients).

| Server | Address to enter in your assistant |
| --- | --- |
| Perl | `http://127.0.0.1:8080/mcp` |
| Python | `http://127.0.0.1:8081/mcp` |

Send the [sample request](#first-sas-result) in the assistant's chat.
For Windows COM, ask the assistant to use `persistent=false` so the job
runs in a single session. When you're done, press **Ctrl+C** in Terminal 1.
Next time, start the server again with the same SAS settings.

<details>
<summary>Run the server in the background on Linux</summary>

```bash
nohup perl server.pl daemon -m production -l http://127.0.0.1:8080 \
  > mcp4sas.server.log 2>&1 &
```

<details>
<summary>Python alternative</summary>

```bash
nohup python server.py daemon --host 127.0.0.1 --port 8081 \
  > mcp4sas.python.server.log 2>&1 &
```

</details>

Right after starting the server, run `echo $!` in the same terminal and
save the process number. To stop that server later, run `kill PID` with
the number you saved in place of `PID`.

</details>

**Which tool should the assistant use?** Use `run_sas_codes_or_files_in_ODA`
for SASPy connections, including local SAS. For a single local batch job,
see [Direct local SAS without SASPy](#direct-local-sas-without-saspy).
Older clients may use the names `run_sas_codes_or_script_in_ODA` and
`run_sas_codes_or_script_on_local_Windows` for these two tools.

<details>
<summary>Send a program and check its progress from an MCP client</summary>

Pass these arguments to `run_sas_codes_or_files_in_ODA` to print five rows
in a persistent session. For Windows COM, set `persistent` to `"false"`.

```json
{
  "sas_codes_or_file": "proc print data=sashelp.class(obs=5); run;",
  "persistent": "1",
  "session_id": "demo"
}
```

If the status is `RUNNING`, the job is still active. Wait for the number of
seconds in `poll_after_seconds`, or about 30 seconds for a long analysis.
Call the same tool with the returned process ID in place of `12345`.

```json
{
  "pid": 12345
}
```

Repeat the status check until the job finishes. Sending the original program
again starts another run.

</details>

Each job gets its own `SAS_Output_MCP4SAS_*` folder. Look there for the SAS
log and any HTML reports your program created.

<a id="minimal-json-rpc-smoke-test"></a>

## Check the server connection

To check the **Perl server**, open a second **Bash** terminal (Cygwin on
Windows) while Terminal 1 is still running. This command asks the server to
list its tools. You can do this before signing in to SAS.

```bash
curl -s http://127.0.0.1:8080/mcp \
  -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}'
```

Look for `run_sas_codes_or_files_in_ODA` and its older name,
`run_sas_codes_or_script_in_ODA`. The Perl server also lists direct local
tools if you [enabled them at startup](#direct-local-sas-without-saspy).
For the Python server, connect your MCP client to port `8081` and open its
tool list.

## Configure AI agents

Use the instructions for your assistant. The examples use the Perl server.
For Python, replace `http://127.0.0.1:8080/mcp` with
`http://127.0.0.1:8081/mcp`. If VS Code already lists MCP4SAS, you can
[try a request](#recommended-agent-workflow) now.

### Codex

With the server running in Terminal 1, open **Terminal 2** where the Codex
CLI is installed. Run the command once for your server.

**Perl server**

```bash
codex mcp add mcp4sas --url http://127.0.0.1:8080/mcp
```

<details>
<summary>Python server</summary>

```bash
codex mcp add mcp4sas --url http://127.0.0.1:8081/mcp
```

</details>

<details>
<summary>Configure Codex by editing a file instead</summary>

Add this section to `~/.codex/config.toml` or to `.codex/config.toml`
in a trusted project.

```toml
[mcp_servers.mcp4sas]
url = "http://127.0.0.1:8080/mcp"
tool_timeout_sec = 120
default_tools_approval_mode = "prompt"
enabled = true
```

</details>

Run `codex` in Terminal 2 or restart an open Codex session. Enter `/mcp`
to check that MCP4SAS is available. Paste the [sample request](#first-sas-result)
into Codex chat and check the age range in the result.
[Codex MCP guide](https://developers.openai.com/codex/mcp)

### Gemini CLI

Add `mcp4sas` to `mcpServers` in your project's `.gemini/settings.json`.
If you're creating a new file, use the complete example below.

```json
{
  "mcpServers": {
    "mcp4sas": {
      "httpUrl": "http://127.0.0.1:8080/mcp"
    }
  }
}
```

In Terminal 2, start or restart Gemini CLI with `gemini`. Ask it to list
the MCP4SAS tools and try the [sample request](#first-sas-result).
[Gemini CLI setup example](https://codelabs.developers.google.com/cloud-gemini-cli-mcp-go)

### Ollama and other local LLM clients

Use a chat app that can talk to both Ollama and an MCP server.

1. If Ollama isn't running, start it with `ollama serve`.
2. In another terminal, download a model with `ollama pull qwen2.5-coder:7b`, or choose one you already have.
3. [Start MCP4SAS](#run-the-mcp-server) and add its address to your chat app. For apps that use `mcpServers` and `url`, the settings look like this.

```json
{
  "mcpServers": {
    "mcp4sas": {
      "url": "http://127.0.0.1:8080/mcp"
    }
  }
}
```

Some apps call the address field `httpUrl`. Once connected, choose the model
in your chat app and try the [example prompts](#recommended-agent-workflow).

### Other MCP clients

For **Streamable HTTP**, name the server `mcp4sas` and enter the
[address for your server](#run-the-mcp-server). For **stdio**, the client
starts the program for you. Give it the path to your Python environment's
executable and the full path to `server.py` as the argument.
[Python client configuration](MCP4SAS_Use_Python/README.md#use-the-python-mcp-server)

## Recommended agent workflow

Start with a small question that you can check yourself. For example, ask
your assistant to create a temporary table.

> Use MCP4SAS in a persistent session named class_demo. Copy SASHELP.CLASS
> into WORK.STUDENTS. Print the first five rows and show me the SAS log path.

Then ask a follow-up that uses the same table.

> In the same class_demo session, use PROC MEANS to calculate the average
> height and weight by age from WORK.STUDENTS. Show the number of students
> in each age group and tell me about any warnings in the SAS log.

Check the results against the log. If the job is still running, ask the
assistant to check its progress using the process ID. For direct local SAS
or Windows COM, send both steps together so the temporary table is still
available.

## MCP server security notes

- Keep the server on `127.0.0.1` so only programs on your computer can reach it.
- Enter your SAS credentials in a [private terminal](#first-sas-oda-login). Keep passwords out of chat and shared logs.
- Read the proposed SAS code and file operations before approving them. Check which data your assistant can read and which files it may replace or delete.

## Synchronize local and remote copies

To get the latest changes from GitHub, open Bash in your MCP4SAS checkout
and run the following command. It merges remote updates and keeps your
edits local.

```bash
bash update_github_upload.sh --pull-only
```

<details>
<summary>Publish your own changes to GitHub</summary>

You'll need permission to push and a configured Git identity. First, preview
which files the script would include. The preview uses the last fetched
version of the remote branch.

```bash
bash update_github_upload.sh --dry-run
```

Review the file list for private code, data, and credentials. When you're
ready to publish, replace the example commit message with your own.

```bash
bash update_github_upload.sh "Update the installation guide"
```

The script commits eligible changes, merges updates, and pushes to
`origin/main` by default. Set `REMOTE_NAME` and `BRANCH_NAME` to select a
different destination. Check out the target branch first. If a merge
conflict occurs, follow the recovery instructions in the terminal.

</details>

## Troubleshooting

Start with the first error in the terminal or the saved SAS log.

| What you see | What to try |
| --- | --- |
| VS Code finds the server, but your program won't run | Run **MCP4SAS: Test Selected SAS**. Check the [selected SAS profile](#configure-saspy-target), then open a new terminal. |
| `No module named saspy` | Check which Python installation the runner uses. [Find SASPy on Windows or Cygwin](docs/SASPY_DISCOVERY_20261122.md) |
| `No SAS process attached` with an encryption key error | Check the [three SAS encryption files](#first-sas-oda-login), your ODA region, and [Java setup](docs/JAVA_SETUP_TROUBLESHOOTING.md). |
| A macro works on Windows but fails on ODA | Check the spelling and case of the filename. For a library with mixed-case names, try [full macro loading](#sas-macro-loading). |
| A temporary table disappears | Use the same [persistent session](#files-saved-data-and-persistent-sessions) for both commands, or save the table in a permanent folder. |
| The report is saved but no browser opens | Open the file listed after `HTML output saved to`. Include `--open-html` on your next run. If the browser still stays closed, see the [browser setup guide](docs/RUNNER_CLI_PARITY.md#open-save-without-opening-or-diagnose). |
| SAS runs out of space (exit `73`) | Reduce the size of temporary tables or free space in your SAS account before running again. |
| The SAS session ended unexpectedly (exit `74`) | Check which outputs were saved before starting a new session. The runner won't automatically repeat the program. |

<details>
<summary>Check a saved log without connecting to SAS</summary>

Replace `output.html.info.txt` with the path to your log.

```bash
./run_sas_codes_or_files_in_ODA.pl --classify-sas-log output.html.info.txt
```

<details>
<summary>Python alternative</summary>

```bash
python run_sas_codes_or_files_in_ODA.py --classify-sas-log output.html.info.txt
```

</details>

</details>

<details>
<summary>Stop an unresponsive SASPy session</summary>

Save any work you can first. Stopping a session loses its temporary tables.
The Perl command can also stop other active MCP4SAS jobs and Java connections
on your computer. Run it from another terminal only after checking those jobs.

```bash
./run_sas_codes_or_files_in_ODA.pl --kill-saspy-sessions
```

**Python alternative.** Replace `demo` with the name of the session you want
to close.

```bash
python run_sas_codes_or_files_in_ODA.py --session-id demo --kill-saspy-sessions
```

</details>

### Local SAS home and Linux STDIO

To keep local files in a predictable place, add
`--dir4local_sas_home ./local_sas_home` to each command. This makes `~`
refer to the same folder across runs.

Without that setting, Perl uses the report folder for a single run and a
folder under `local/sas-home/` for a persistent session. Python uses the home
folder it finds in SAS. [Local file examples and Linux STDIO setup](docs/LOCAL_SAS_HOME.md)

<a id="sas-library-and-sample-book-regression-evidence"></a>

### SAS macro libraries and book examples

[Browse the macros in your SAS library](docs/MACROPARAS_SOURCE_VIEWER.md)
to see how each one works. If you have the companion files for
[statistical graphics](tests/statistical_graphics_book/README.md) or
[meta-analysis](tests/meta_analysis_book/README.md), follow the guide for
your book to run the examples with your copy.
