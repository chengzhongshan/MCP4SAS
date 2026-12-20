use strict;use warnings;use FindBin;use Test::More;
use IPC::Open3 qw(open3);
use Symbol qw(gensym);
use File::Temp qw(tempdir);
use JSON::PP qw(decode_json);
use lib "$FindBin::Bin/../MCPDeps";
use SAS_Source_Analysis;
my $percent=q{%macro text; %let suffix=%str( %%); %mend; %actual_macro;};
is_deeply(SAS_Source_Analysis::analyze_source($percent)->{findings},[],
    'escaped percent leaves the following parenthesis and MEND unmasked');
like(SAS_Source_Analysis::macro_dependency_view($percent),qr/%actual_macro/,
    'source after the escaped percent retains macro dependencies');
is(SAS_Source_Analysis::analyze_source(q{%let x=%str(%%%); })->{findings}[0]{type},
    'unclosed_macro_invocation','only the first two percent characters are consumed as a pair');
for my $name(qw(run_sas_codes_or_files_in_ODA.pl run_sas_codes_or_script_in_ODA.pl)){
 open my$f,'<',"$FindBin::Bin/../$name"or die$!;my$s=do{local$/;<$f>};
 like($s,qr/if \(SAS_Source_Analysis::include_target_needs_runtime_resolution\(\$target\)\) \{.*?next;.*?my \$remote_target = normalize_remote_include_path/s,"$name defers dynamic target before remote resolution");
}
open my$f,'<',"$FindBin::Bin/../server.pl"or die$!;my$s=do{local$/;<$f>};like($s,qr/is_local_file_candidate\(\$sas_input\).*?-f \$sas_input/s,'server guards filesystem probe');require File::Compare; is(File::Compare::compare("$FindBin::Bin/../run_sas_codes_or_files_in_ODA.pl", "$FindBin::Bin/../run_sas_codes_or_script_in_ODA.pl"),0,'compatibility runners are byte-identical, as required by the installer');

sub dry_run {
    my ($profile, $mode) = @_;
    my $stderr = gensym();
    my $pid = open3(my $stdin, my $stdout, $stderr, $^X,
        "$FindBin::Bin/../run_sas_codes_or_files_in_ODA.pl", '--dry-run',
        '--code', '%put MCP4SAS_DRY_RUN;', '--saspy-cfgname', $profile, '--oda-macro-loading', $mode);
    close $stdin;
    my $output = do { local $/; <$stdout> // '' };
    my $errors = do { local $/; <$stderr> // '' };
    waitpid($pid, 0);
    return ($? >> 8, $output . $errors);
}

{
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = '0';
    my ($exit, $output) = dry_run('oda', 'full');
    is($exit, 0, 'full mode is accepted for ODA');
    like($output, qr/^SAS OnDemand macro loading: full \(SAS_ODA_AUTOLOAD_MACROS=1\)/m,
        'full overrides a targeted launcher default');
}
{
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = '1';
    my ($exit, $output) = dry_run('oda', 'targeted');
    is($exit, 0, 'targeted mode is accepted for ODA');
    like($output, qr/^SAS OnDemand macro loading: targeted \(SAS_ODA_AUTOLOAD_MACROS=0\)/m,
        'targeted overrides an inherited full default');
}
{
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = '1';
    my ($exit, $output) = dry_run('oda', 'none');
    is($exit, 0, 'none mode is accepted for ODA');
    like($output, qr/^SAS OnDemand macro loading: none \(SAS_ODA_AUTOLOAD_MACROS=0\)/m,
        'none overrides an inherited full default');
}
my ($local_exit, $local_output) = dry_run('winlocal', 'full');
isnt($local_exit, 0, 'ODA macro mode is rejected for Windows SAS');
like($local_output, qr/requires the oda SASPy profile/, 'invalid target gets an actionable error');
my ($invalid_exit, $invalid_output) = dry_run('oda', 'unknown');
isnt($invalid_exit, 0, 'unknown macro mode is rejected');
like($invalid_output, qr/--oda-macro-loading must be targeted, full, or none/,
    'invalid mode lists all supported values');

{
    my $folder = tempdir(CLEANUP => 1);
    local $ENV{SASPY_CFGFILE} = "$folder/missing config.py";
    for my $entry (qw(files script)) {
        my $stderr = gensym();
        my $pid = open3(my $in, my $out, $stderr, $^X,
            "$FindBin::Bin/../run_sas_codes_or_${entry}_in_ODA.pl",
            '--saspy-cfgname', 'winlocal', '--codes', 'proc print data=sashelp.class; run;');
        close $in;
        my $message = do { local $/; (<$out> // '') . (<$stderr> // '') };
        waitpid($pid, 0);
        isnt($?, 0, "$entry rejects a deleted SASPy configuration");
        like($message, qr/SASPY_CFGFILE: .*missing config\.py.*Switch SAS Target.*new terminal/s,
            "$entry identifies the stale terminal setting and recovery command");
        unlike($message, qr/Running SAS code|intermediate directory|Traceback/,
            "$entry checks the configuration before creating a job");
    }
}

# The workflow sets PIPELINE_PYTHON_BIN. Keep Perl-only installations usable.
SKIP: {
    my $python = $ENV{PIPELINE_PYTHON_BIN};
    skip 'Set PIPELINE_PYTHON_BIN to check the Python runners', 21 unless $python;
    chdir "$FindBin::Bin/.." or die $!;
    my $dir = tempdir('macro-policy-XXXXXX', DIR => '.', CLEANUP => 1);
    # Exercise long macro bodies, inert tokens, and diagnostics after skipped lines.
    my $large = "%macro demo;\n" . ("  %local x; /* %mend; */\n" x 600)
        . "%mend;\ndata t; input x \$; datalines4;\n%return;\n;;;;\nrun;\n%if: %return;\n%mend;\n";
    my $locations = sub { [map { [$_->{type}, $_->{line}] } @{$_[0]}] };
    my $expected = $locations->(SAS_Source_Analysis::open_code_macro_issues($large));
    is_deeply($expected, [['open_code_macro_control',607], ['open_code_mend',608]],
        'Perl preserves locations after a long macro, inline data and a label');
    for my $pair (['large.sas', $large], ['setup.sas', '%nested();'], ['nested.sas', '%macro nested; %mend;'],
                  ['caller.sas', '%include "setup.sas"; %provided_by_session();']) {
        open my $fh, '>', "$dir/$pair->[0]" or die $!;
        print {$fh} $pair->[1];
        close $fh or die $!;
    }
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = '1';
    for my $entry (qw(files script)) {
        my $invoke = sub {
            my ($profile, $mode, $file) = @_;
            $file //= 'caller.sas';
            my $stderr = gensym();
            my $pid = open3(my $in, my $out, $stderr, $python,
                "run_sas_codes_or_${entry}_in_ODA.py", '--dry-run', '--file', "$dir/$file",
                '--saspy-cfgname', $profile, '--oda-macro-loading', $mode);
            close $in;
            my $body = do { local $/; <$out> // '' };
            my $errors = do { local $/; <$stderr> // '' };
            waitpid($pid, 0);
            return ($?, $body, $errors);
        };
        my ($exit, $body, $errors) = $invoke->('oda', 'none');
        is($exit, 0, "$entry accepts none") or diag $errors;
        my $report = decode_json($body || '{}');
        is($report->{oda_macro_loading}, 'none', "$entry reports explicit none");
        my $deps = $report->{dependencies};
        is_deeply($deps->{remote_macros}, [], "$entry omits remote lookup");
        is_deeply($deps->{local_macros}, [], "$entry skips implicit helpers inside includes");
        is_deeply([map { s{.*[/\\]}{}r } @{$deps->{uploads}}], ['setup.sas'],
            "$entry keeps explicit includes and suppresses inherited full imports");
        my ($code, $text) = $invoke->('oda', 'targeted');
        is($code, 0, "$entry accepts targeted");
        my $targeted = decode_json($text || '{}')->{dependencies};
        like(join(',', @{$targeted->{local_macros}}), qr/nested\.sas$/, "$entry still resolves targeted helpers");
        my ($windows_exit) = $invoke->('winlocal_com', 'none');
        isnt($windows_exit, 0, "$entry rejects ODA options for Windows");
        my ($status, $large_json, $err) = $invoke->('oda', 'none', 'large.sas');
        is($status, 0, "$entry analyzes the large program offline") or diag $err;
        my $large_report = decode_json($large_json || '{}');
        is_deeply($locations->($large_report->{advisories} || []), $expected,
            "$entry reports the same macro errors and lines as Perl");
    }
}
subtest 'UTF-8 source signatures from editors and PowerShell' => sub {
    my $bom = "\xEF\xBB\xBF";
    my $raw = "data test; x='a${bom}b'; run;";
    is(SAS_Source_Analysis::without_source_bom($bom.$raw), $raw, 'remove only the initial raw signature');
    is(SAS_Source_Analysis::without_source_bom("\x{FEFF}%put hello;"), '%put hello;', 'accept decoded Perl text');
    is(SAS_Source_Analysis::without_source_bom($raw), $raw, 'preserve embedded bytes');
    SKIP: {
        my $python = $ENV{PIPELINE_PYTHON_BIN};
        skip 'Set PIPELINE_PYTHON_BIN for the Python stdin cases', 2 unless $python;
        local $ENV{PYTHONIOENCODING} = 'cp1252';
        my $cmd = 'from MCP4SAS_Use_Python.cli import read_code_argument; print(read_code_argument(chr(45)).encode().hex())';
        for my $pair ([$bom.$raw, $raw], ["%put \xE9;", "%put \xC3\xA9;"]) {
            my $pid = open3(my $in, my $out, my $err = gensym(), $python, '-c', $cmd);
            binmode $in;
            print $in $pair->[0];
            close $in;
            my $hex = <$out> // '';
            $hex =~ s/\s+\z//;
            my $message = do { local $/; <$err> // '' };
            waitpid($pid,0);
            is($hex, unpack('H*',$pair->[1]), 'use signed UTF-8 or retain the stdin code page') or diag $message;
        }
    }
};
done_testing();
