#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use Digest::SHA qw(sha256_hex);
use File::Spec;
use File::Path qw(make_path);
use FindBin qw($Bin);
use lib $Bin, "$Bin/../../MCPDeps";
use Getopt::Long qw(GetOptions);
use IO::Socket::INET;
use JSON::PP;
use SAS_ODA_Macro_Work;
use SAS_Macro_Cases;
use SAS_Sample_Audit;
use Time::HiRes qw(time sleep);

my ($out, $library, $config, $only, $live, $audit_only);
my ($batch_size, $submission_timeout);
my $runner = 'perl-mcp';
my $round = 1;
my $profile = 'winlocal';
GetOptions('runner=s' => \$runner, 'live' => \$live, 'out=s' => \$out, 'library=s' => \$library,
    'config=s' => \$config, 'only=s' => \$only, 'batch-size=i' => \$batch_size,
    'round=i' => \$round, 'target=s' => \$profile, 'audit-only' => \$audit_only,
    'timeout=i' => \$submission_timeout)
    or die "Invalid options\n";
$batch_size //= $round == 3 ? 25 : $round <= 2 ? 5 : 20;
my @catalog_files = qw(cases.pl cases_round2.pl cases_round3.pl cases_online_samples.pl
    cases_online_samples_round2.pl cases_online_samples_round3.pl cases_online_samples_round4.pl
    cases_online_samples_round5.pl cases_online_samples_round6.pl cases_online_samples_round7.pl
    cases_round11.pl);
my $macro_round = $round <= 3 || $round == 11;
my $windows = $profile eq 'winlocal' || $profile eq 'winlocal_com';
$submission_timeout //= $windows ? 600 : ($round >= 5 ? 240 : 120);
die "--timeout must be a positive number of seconds\n" unless $submission_timeout > 0;
my %entries = ('python-files' => 'run_sas_codes_or_files_in_ODA.py',
    'python-script' => 'run_sas_codes_or_script_in_ODA.py');
my $entry = $entries{$runner};
die "Usage: perl tests/macro_library50/run_live.pl (--audit-only [--out NEW_DIR] | --live --out NEW_DIR) [--runner perl-mcp|python-files|python-script] [--target winlocal|winlocal_com|oda] [--config SASPY_CONFIG] [--library MACROS] [--round 1..11] [--only ID,ID] [--batch-size N] [--timeout SECONDS]\n"
    unless (($audit_only && !$live) || ($live && $out && !$audit_only))
        && ($runner eq 'perl-mcp' || $entry) && $batch_size > 0 && $round >= 1 && $round <= @catalog_files
        && ($windows || $profile eq 'oda');
die "Windows SAS requires --config and the macro rounds also require --library\n"
    if $live && $windows && (!$config || ($macro_round && !$library));
die "SAS OnDemand requires --library for the macro rounds 1 through 3 and 11\n"
    if $live && !$windows && $macro_round && !$library;
die "The self-contained SAS OnDemand rounds 4 through 10 do not require --library\n"
    if !$windows && !$macro_round && $library;

my $repo = abs_path("$Bin/../..");
my @catalogs;
for my $file (@catalog_files[0 .. $round-1]) {
    my $catalog = do "$Bin/$file";
    die "Could not load $file: $@ $!\n" unless $catalog;
    push @catalogs, $catalog;
}
my $cases = pop @catalogs;
my %seen;
my $sample_audit;
if ($round >= 4) {
    $sample_audit = SAS_Sample_Audit::check_cases($repo, sas_path($repo), $cases, \@catalogs);
}
if ($macro_round) {
    my %primary = map { lc($_->{macro}) => 1 } @$cases;
    my $historical_pattern = '(' . join('|', sort keys %primary) . ')';
    open my $prior, '-|', 'git', '-C', sas_path($repo), 'grep', '-oihwIE', $historical_pattern,
        '--', 'tests', 'examples', 'tools', 'MCP4SAS_Use_Python', ':(exclude)tests/macro_library50/**' or die $!;
    while (<$prior>) {
        s/[\r\n]+\z//;
        $seen{lc $_} = 1;
    }
    close $prior;
    die "Could not audit the historical test corpus\n" if $? != 0 && $? != 256;
    for my $catalog (@catalogs) {
        $seen{$_} = 1 for grep { $primary{$_} } map { lc $_->{macro} } @$catalog;
        if ($round == 11) {
            for my $case (@$catalog) {
                $seen{$_} = 1 for grep { $primary{$_} } map { lc } @{$case->{helpers} || []};
            }
        }
    }
    # ML42 through ML44 add new inputs and file export to the earlier pivot coverage.
    my @unexpected = grep { $round != 1 || $_ ne 'longdsd2matlabmatrix' } sort keys %seen;
    die "Review newly discovered historical macro coverage: @unexpected\n" if @unexpected;
}

my (%available, %selected);
for my $case (@$cases) {
    die "Duplicate case ID $case->{id}\n" if $available{$case->{id}}++;
}
for my $id (defined $only ? split(/,/, $only, -1) : keys %available) {
    $id =~ s/^\s+|\s+$//g;
    die "Unknown case ID: $id\n" unless $available{$id};
    die "Duplicate case ID: $id\n" if $selected{$id}++;
}
my @selected = grep { $selected{$_->{id}} } @$cases;
die "No cases selected\n" unless @selected;
if ($audit_only) {
    print JSON::PP->new->canonical->pretty->encode({
        round => $round, selected => scalar @selected, audit => $sample_audit,
        historical_primary_macros => [sort keys %seen] });
    exit 0 unless $out;
}

require Mojo::UserAgent if $live && !$entry;
my $cfg = $config ? abs_path($config) : undef;
my $macros = $library ? abs_path($library) : undef;
die "SASPy configuration file must exist\n" if $config && (!$cfg || !-f $cfg);
die "SAS macro directory must exist\n" if $library && (!$macros || !-d $macros);
my $oda_library = $live && !$windows && $macros ? SAS_ODA_Macro_Work::library_index($macros) : undef;
my $target = File::Spec->file_name_is_absolute($out) || $out =~ m{^[A-Za-z]:[/\\]}
    ? $out : File::Spec->rel2abs($out);
mkdir $target or die "Output directory must be new: $target: $!\n";
$target = abs_path($target);

sub save {
    my ($path, $content) = @_;
    open my $file, '>:raw', $path or die "Cannot write $path: $!\n";
    print {$file} $content;
    close $file or die "Cannot close $path: $!\n";
}

sub read_file {
    my ($path) = @_;
    open my $file, '<:raw', $path or return '';
    return do { local $/; <$file> // '' };
}

sub sas_path {
    my ($path) = @_;
    if ($^O eq 'cygwin') {
        open my $conversion, '-|', 'cygpath', '-am', $path or die $!;
        my $converted = <$conversion> // '';
        close $conversion or die "cygpath failed for $path\n";
        $converted =~ s/[\r\n]+\z//;
        die "cygpath returned no path for $path\n" unless length $converted;
        return $converted;
    }
    $path =~ s{\\}{/}g;
    return $path;
}

sub macro_loaded_from_library {
    my ($runtime, $library, $macro) = @_;
    # MAUTOLOCDISPLAY can wrap a long path in the middle of a filename.
    my $line_wrap = '[ \t]*\r?\n[ \t]+';
    my $path = join "(?:$line_wrap)?", map { quotemeta } split //, "$library/$macro.sas";
    return $runtime =~ /^MAUTOLOCDISPLAY\(\Q$macro\E\):[^\r\n]*?from the autocall file[ \t]*(?:$line_wrap)?$path[ \t]*\r?$/mi;
}

for my $case (@selected) {
    save("$target/$case->{id}.sas", $case->{source});
}
exit 0 if $audit_only;

my ($owner, $pid, $port, $ua, $tool);
my $request_id = 0;
END {
    if (defined($owner) && $$ == $owner && defined($pid) && $pid > 0) {
        local $?;
        kill 'TERM', $pid;
        waitpid $pid, 0;
    }
}

sub rpc {
    my ($method, $params) = @_;
    my $response = $ua->post("http://127.0.0.1:$port/mcp" => json => {
        jsonrpc => '2.0', id => ++$request_id, method => $method, params => $params,
    })->result;
    die "MCP HTTP error " . ($response->code // 'unknown') . "\n" unless $response->is_success;
    my $reply = $response->json;
    die "MCP returned an invalid response\n" unless ref($reply) eq 'HASH';
    die "MCP error: $reply->{error}{message}\n" if $reply->{error};
    return $reply->{result};
}

unless ($entry) {
    my $listener = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1) or die $!;
    $port = $listener->sockport;
    close $listener;
    $pid = fork();
    die "Cannot fork the MCP server: $!\n" unless defined $pid;
    if (!$pid) {
        chdir $target or die $!;
        delete $ENV{SAS_LOCAL_HOME_DIR};
        $ENV{OPEN_RESULT} = '0';
        $ENV{SAS_ODA_AUTOLOAD_MACROS} = '0';
        open STDOUT, '>', 'server.log' or die $!;
        open STDERR, '>&', \*STDOUT or die $!;
        exec $^X, "$repo/server.pl", 'daemon', '-m', 'production', '-l', "http://127.0.0.1:$port";
        die "Cannot launch server.pl: $!\n";
    }
    $owner = $$;

    $ua = Mojo::UserAgent->new;
    $ua->connect_timeout(3)->request_timeout(35)->inactivity_timeout(35);
    my $catalog;
    for (1 .. 40) {
        $catalog = eval { rpc('tools/list', {}) };
        last if $catalog;
        sleep 0.25;
    }
    die "MCP server did not expose its tools; see $target/server.log\n" unless $catalog;
    ($tool) = grep { $_->{name} eq 'run_sas_codes_or_files_in_ODA' } @{$catalog->{tools}};
    die "MCP SASPy tool was not found\n" unless $tool;
}

sub submit_python {
    my ($args, $prefix, $file_mode) = @_;
    my $python = $ENV{PIPELINE_PYTHON_BIN} || 'python';
    my @cmd = ($python, sas_path("$repo/$entry"), '--saspy-cfgname', $args->{saspy_cfgname},
        '--output-prefix', sas_path($prefix), '--no-open-html',
        '--run-timeout-seconds', $args->{run_timeout_seconds});
    for my $key (qw(saspy_cfgfile local_sas_macro_dir oda_macro_loading dir4local_sas_home)) {
        next unless defined $args->{$key};
        my $option = $key;
        $option =~ tr/_/-/ unless $key eq 'dir4local_sas_home';
        push @cmd, '--' . $option, $args->{$key};
    }
    if ($file_mode) {
        push @cmd, '--file', $args->{sas_codes_or_file};
    } else {
        # Long programs exceed the Windows command line limit. Exercise --code via stdin.
        save("$prefix.stdin.sas", $args->{sas_codes_or_file});
        push @cmd, '--code', '-';
    }
    my $child = fork();
    die "Cannot fork the Python runner: $!\n" unless defined $child;
    if (!$child) {
        chdir $target or die $!;
        delete $ENV{SAS_LOCAL_HOME_DIR};
        if (!$file_mode) { open STDIN, '<:raw', "$prefix.stdin.sas" or die $!; }
        open STDOUT, '>:raw', "$prefix.cli.log" or die $!;
        open STDERR, '>&', \*STDOUT or die $!;
        exec { $python } @cmd;
        die "Cannot run $entry: $!\n";
    }
    waitpid($child, 0) == $child or die "Could not wait for $entry: $!\n";
    my $exit = $? & 127 ? 128 + ($? & 127) : $? >> 8;
    my $status = decode_json(read_file("$prefix/output.html.run.status.json") || '{}');
    my $result = decode_json(read_file("$prefix/result.json") || '{}');
    my $ok = SAS_Macro_Cases::python_evidence($status, $result, $exit);
    save("$prefix.log", read_file("$prefix/output.html.info.txt"));
    return { status => $ok ? 'COMPLETE' : 'FAILED', exit_code => $exit };
}

my (@batches, @batch);
for my $case (@selected) {
    if (@batch && ($case->{local_home} || @batch == $batch_size)) {
        push @batches, [@batch];
        @batch = ();
    }
    if ($case->{local_home}) { push @batches, [$case]; }
    else { push @batch, $case; }
}
push @batches, [@batch] if @batch;

my $json = JSON::PP->new->canonical->pretty;
my $library_win = $macros ? sas_path($macros) : undef;
my $cfg_path = $cfg ? sas_path($cfg) : undef;
my $file_input_label = $profile eq 'oda' ? 'MCP client SAS file path' : 'Windows SAS file path';
my $execution = $entry ? "$entry via SASPy ($profile)"
    : $windows ? 'Perl server.pl via Windows SASPy' : 'Perl server.pl via SAS OnDemand for Academics';
my %server_info;
unless ($entry) {
    $server_info{explicit_local_home_advertised} = $tool->{inputSchema}{properties}{dir4local_sas_home}
        ? JSON::PP::true : JSON::PP::false;
}
my @results;
$| = 1;
print "Starting ", scalar(@selected), " cases in ", scalar(@batches), " SAS submissions ($runner, $profile). Results: $target\n";
my $batch_number = 0;
for my $batch (@batches) {
    ++$batch_number;
    my $label = @$batch == 1 ? $batch->[0]{id} : "$batch->[0]{id}-$batch->[-1]{id}";
    # An explicit SAS HOME is exercised separately as it changes file paths.
    my $stage;
    if ($batch->[0]{local_home} && $windows) {
        $stage = "$target/$label staging";
        make_path($stage);
        save("$stage/mcp-library-owner.txt", "MCP4SAS validation staging\n");
    }
    my $code = join "\n", map { $_->{source} } @$batch;
    my $sources = $oda_library ? SAS_ODA_Macro_Work::sources_for_cases($oda_library, $batch) : undef;
    if ($sources) {
        $code = SAS_ODA_Macro_Work::prelude($sources, $batch->[0]{local_home}) . $code;
        $code .= SAS_ODA_Macro_Work::export_assertion() if $batch->[0]{local_home};
    }
    $code = "ods exclude all;\n$code" if $round == 3;
    $code = "ods graphics off;\n$code" if $round >= 5;
    my ($first_case_number) = $batch->[0]{id} =~ /^(?:ML)(\d+)$/;
    my $file_submission = $round == 2
        || ($round == 3 && int(($first_case_number - 101) / 25) % 2 == 0)
        || (($round == 4 || $round == 5) && int(($first_case_number - 601) / 20) % 2 == 0)
        || ($round >= 6 && $batch_number % 2 == 1);
    my $input = $code;
    if ($file_submission) {
        my $program_path = "$target/$label source.sas";
        save($program_path, $code);
        $input = sas_path($program_path);
    }
    my $out_log = "$target/$label.log";
    my %arguments = (sas_codes_or_file => $input, saspy_cfgname => $profile,
        wait_seconds => ($round > 1 ? 0 : 20), max_log_chars => 0,
        run_timeout_seconds => $submission_timeout, persistent => 'false', output_file => sas_path($out_log));
    $arguments{saspy_cfgfile} = $cfg_path if defined $cfg_path;
    $arguments{oda_macro_loading} = 'none' if $oda_library;
    $arguments{local_sas_macro_dir} = $library_win if defined $library_win && $windows;
    $arguments{dir4local_sas_home} = sas_path($stage) if $stage;
    my $started = time;
    my ($response, $state);
    my $polls = 0;
    if ($entry) {
        $state = submit_python(\%arguments, "$target/$label", $file_submission);
    } else {
        $response = rpc('tools/call', { name => $tool->{name}, arguments => \%arguments });
        $state = $response->{structuredContent};
        my $deadline = $started + $submission_timeout + 30;
        while (($state->{status} // '') eq 'RUNNING' && time < $deadline) {
            sleep 2;
            ++$polls;
            $response = rpc('tools/call', { name => $tool->{name}, arguments => {
                pid => $state->{pid}, wait_seconds => 5, max_log_chars => 0,
            }});
            $state = $response->{structuredContent};
        }
        save("$target/$label.mcp.json", $json->encode($response));
    }
    my $log = read_file($out_log);
    my ($runtime) = $log =~ /^=== SAS Log ===\r?\n(.*?)(?:^=== Output ===|\z)/ms;
    $runtime //= '';
    $runtime =~ s{\\}{/}g;
    my ($work_path) = $runtime =~ /^MCP4SAS_AUTOCALL_WORK=(\/[^\r\n]+?)\s*$/m;
    my $logged_library = $oda_library ? $work_path : $library_win;
    my $evidence = $entry
        ? SAS_Macro_Cases::log_evidence($state->{status} eq 'COMPLETE', $runtime, $batch)
        : SAS_Macro_Cases::batch_evidence($response, $runtime, $batch);
    my @errors = @{$evidence->{errors}};
    my $elapsed = 0 + sprintf('%.2f', time - $started);
    # MAUTOLOCDISPLAY reports the first load once per SAS session.
    my %loaded;
    for my $case (@$batch) {
        my $id = $case->{id};
        my @not_found;
        for my $macro (grep { length } $case->{macro}, @{$case->{helpers} || []}) {
            $loaded{$macro} //= defined $logged_library
                && macro_loaded_from_library($runtime, $logged_library, $macro) ? 1 : 0;
            push @not_found, $macro unless $loaded{$macro};
        }
        my $marker_count = $evidence->{count}{$id} // 0;
        my $completed = $marker_count == 1;
        my $file_check = 1;
        if ($stage) {
            my $matrix = read_file("$stage/matrix.tab");
            my $rows = read_file("$stage/rowlabels.txt");
            my $columns = read_file("$stage/collabels.txt");
            $file_check = $matrix =~ /^0\s+-9\s+-2\s+5\s*$/ && $rows =~ /^r1\s+r2\s*$/ && $columns =~ /^A\s+B\s*$/i;
        } elsif ($case->{local_home}) {
            $file_check = $runtime =~ /^MCP4SAS_ODA_EXPORT_PASS=\Q$id\E\s*$/m;
        }
        my $pass = $evidence->{clean} && $completed && !@not_found && $file_check;
        my $status = $pass ? 'pass' : $runtime =~ /^ERROR: MCP4SAS_LIBRARY_FAIL=\Q$id\E\b/m ? 'assertion_failed' : 'unverified';
        push @results, { id => $id, title => $case->{title}, macro => $case->{macro},
            status => $status, submission => $label, elapsed_seconds => $elapsed,
            terminal => $state->{status} // 'UNKNOWN', missing_provenance => \@not_found,
            source_sha256 => sha256_hex($case->{source}), ($entry ? () : (job_polls => $polls)),
            marker_count => $marker_count, sas_errors => scalar @errors, exit_code => $state->{exit_code},
            unexpected_markers => $evidence->{unexpected},
            expected_sha256 => sha256_hex($case->{expected}),
            input_mode => $file_submission ? 'file' : $entry ? 'stdin' : 'inline',
            (!$macro_round ? (technique => $case->{technique}, reference => $case->{reference}) : ()),
            assertion_marker => $completed ? JSON::PP::true : JSON::PP::false,
            ($case->{local_home} ? (exported_files_verified => $file_check ? JSON::PP::true : JSON::PP::false) : ()) };
    }
    save("$target/results.json", $json->encode({
        runner => $runner, execution => $execution, %server_info,
        round => $round, profile => $profile,
        submission_method => $entry ? 'Python CLI --file or --code -'
            : $round == 1 ? 'inline SAS source' : $round == 2 ? $file_input_label
            : "$file_input_label or inline SAS source",
        ($sample_audit ? (sample_audit => $sample_audit) : ()),
        historical_primary_macros => [sort keys %seen],
        results => \@results }));
    printf "%s %s %.2fs, %d SAS errors\n", $label, $state->{status} // 'UNKNOWN', $elapsed, scalar @errors;
}
my $passed = grep { $_->{status} eq 'pass' } @results;
my $clean = !grep { $_->{terminal} ne 'COMPLETE' } @results;
print "$passed/", scalar(@selected), " cases verified. Results: $target/results.json\n";
exit($passed == @selected && $clean ? 0 : 1);
