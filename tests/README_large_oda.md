# Test large file transfers on SAS OnDemand

Use the offline test after changing either Python entry point or the file
transfer code. Use the live test when you want to confirm that OnDemand
can receive a large file, read all its rows and send back the same bytes.

Run the following commands from the MCP4SAS project root.

## Offline check

```bash
perl tests/test_oda_transfer_progress.pl
```

This test needs Perl and Python. It uses no SAS account or network access.
It checks the progress display, the 10 MiB cutoff, incomplete copies,
replacing an existing download, an unavailable monitoring connection, JSON
output, local SAS and the option to turn progress off. The runner regression
workflow runs this test and checks the syntax of the live script.

## Live check with Perl and Python

First [configure SAS OnDemand](../README.md#sas-oda). Use the same terminal
and SASPy configuration you normally use with MCP4SAS.

```bash
perl tests/run_live_oda_large_file.pl --live
```

The test runs Python first, then Perl. Each gets a fresh persistent session.
To run just one, choose one of the following commands.

```bash
perl tests/run_live_oda_large_file.pl --live --runner python
perl tests/run_live_oda_large_file.pl --live --runner perl
```

- The test uses `PIPELINE_PYTHON_BIN` or `python` to start the Python runner.
  Supply `--python PATH` to select a specific interpreter.
- Allow at least 160 MB of free space in your ODA home directory and 320 MB
  locally, plus room for logs and temporary files. Both tests together upload
  and download about 640 MB. Allow several minutes per transfer.
- Use `--out NEW_DIRECTORY` for a new results directory. By default the script
  creates a unique `SAS_Output_large_*` directory at the project root.
- Use `--keep-files` to retain the local CSV and downloads. This uses about
  480 MB for both runners. Keep results and SAS logs private.
- The live script requires `--live`. GitHub Actions does not log in to your
  account or run this transfer.

## What counts as a pass?

The script generates a **160,000,017-byte CSV** with a header and one million
rows. It checks that the randomly chosen remote path is unused before each
upload and verifies the exact remote size afterward. The saved `read.sas`
checks the row IDs, values and field lengths. The expected total is
49,999,615,708 with zero bad rows. The download must have the original size
and SHA-256 digest.

Both runners check that upload and download percentages increase from 0%
through at least one intermediate value to 100% on stderr. A persistent Perl
session now reports download progress in the terminal for files of at least
10 MiB. It checks the downloaded size before reporting 100%. Restart a
previously running helper after an upgrade to pick up this change.
The upload monitor uses a temporary second ODA session. If your account
cannot open that connection, the test can flag missing progress even when
the CSV itself arrived intact.

Open `verification.json` for timings and results. Look under `python/` or
`perl/` for the command logs and SAS output. Each directory contains
`upload.stderr` and `download.stderr` with the progress updates.

Each runner removes its temporary ODA file and checks that it is gone.
If the process is interrupted, use the exact filename in `read.sas` to
check for a leftover file before removing it. No pattern-based deletion is used.
