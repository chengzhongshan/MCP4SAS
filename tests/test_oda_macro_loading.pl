#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename ();
use File::Path qw(make_path);
use File::Temp qw(tempdir tempfile);
use FindBin qw($Bin);
use JSON::PP qw(decode_json);
use Test::More;
use lib "$Bin/../MCPDeps";
use SAS_ODA_Runner;
use SAS_Source_Analysis;

{
    package MacroLoadingRunner;
    our @ISA = ('SAS_ODA_Runner');

    sub get_sas_home_path { return '/test-sas-home'; }
    sub upload { die 'Expected the dependency batch, not a separate upload'; }

    sub transfer_many {
        my ($self, $payload) = @_;
        my @uploads;
        for my $upload (@{$payload->{uploads}}) {
            my $name = File::Basename::basename($upload->{local_path});
            open my $source, '<:raw', $upload->{local_path} or die $!;
            my $content = do { local $/; <$source> };
            close $source or die $!;
            push @{$self->{uploaded}}, $name;
            $self->{source_by_name}{$name} = $content;
            push @uploads, { %$upload, remote_path => "/test-sas-home/$name" };
        }
        return { uploads => \@uploads };
    }
}

my $root = abs_path("$Bin/..");
my $scratch = tempdir('mcp4sas-macro-loading-XXXXXX', TMPDIR => 1, CLEANUP => 1);
my $python = $ENV{PIPELINE_PYTHON_BIN};
if (!$python && open(my $record, '<', "$root/.venv-pipeline/.python-bin")) {
    $python = <$record> // '';
    $python =~ s/[\r\n]+\z//;
    close $record or die $!;
}
$python ||= "$root/.venv-pipeline/bin/python";
chdir $root or die $!;
local $ENV{SASPY_CFGNAME} = 'oda';
local $ENV{SAS_ODA_AUTOLOAD_MACROS} = '0';
local $ENV{SAS_ODA_VALIDATED_MACRO_DIR} = '';

sub run_cli {
    my ($executable, @args) = @_;
    my ($stderr, $stderr_path) = tempfile(DIR => $scratch);
    my ($stdout, $exit);
    {
        # Capture both streams without a shell or competing pipes.
        open my $original_stderr, '>&', \*STDERR or die $!;
        open STDERR, '>&', $stderr or die $!;
        my $pid = open my $pipe, '-|', $executable, @args;
        my $spawn_error = $!;
        open STDERR, '>&', $original_stderr or die $!;
        die "Cannot start $executable: $spawn_error" unless defined $pid;
        $stdout = do { local $/; <$pipe> // '' };
        close $pipe;
        $exit = $?;
    }
    seek $stderr, 0, 0 or die $!;
    my $errors = do { local $/; <$stderr> // '' };
    close $stderr or die $!;
    return ($exit, $stdout, $errors);
}

sub save_fixture {
    my ($path, $source) = @_;
    open my $file, '>:raw', $path or die $!;
    print {$file} "$source\n";
    close $file or die $!;
}

my $programs = "$scratch/with spaces";
my $library = "$scratch/library";
make_path($programs, $library);
save_fixture("$programs/outer.sas", q{%include 'parent.sas';});
save_fixture("$programs/parent.sas", q{%macro qa_parent; %qa_helper; %qa_helper; %mend;});
save_fixture("$programs/explicit.sas", q{%macro qa_helper; %put EXPLICIT_HELPER; %mend;});
save_fixture("$library/qa_helper.sas", q{%macro qa_helper; %qa_oda_leaf; %mend;});
my $parent_call = qq{%include '$programs/outer.sas'; %qa_parent;};
my @perl_cli = ("$root/run_sas_codes_or_files_in_ODA.pl", '--dry-run', '--code', '%put TEST;');

subtest '01 targeted mode overrides inherited full loading' => sub {
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = '1';
    my ($exit, $stdout) = run_cli($^X, @perl_cli, '--oda-macro-loading', 'targeted');
    is($exit, 0, 'targeted mode accepted');
    like($stdout, qr/^SAS OnDemand macro loading: targeted \(SAS_ODA_AUTOLOAD_MACROS=0\)/m,
        'targeted disables full macro import');
};

subtest '02 full mode overrides inherited targeted loading' => sub {
    my ($exit, $stdout) = run_cli($^X, @perl_cli, '--oda-macro-loading', 'full', '--session-id', 'legacy_case');
    is($exit, 0, 'full mode accepted');
    like($stdout, qr/^SAS OnDemand macro loading: full \(SAS_ODA_AUTOLOAD_MACROS=1\)/m,
        'full import requested');
    like($stdout, qr/^DRY-RUN: persistent=1 session_id=legacy_case/m, 'selected session can be reused');
};

subtest '03 explicit opt-out and macro loading mode validation' => sub {
    my ($mode_exit, $mode_stdout, $mode_errors) = run_cli($^X, @perl_cli, '--oda-macro-loading', 'automatic');
    isnt($mode_exit, 0, 'unexpected mode fails');
    like($mode_errors, qr/must be targeted, full, or none/, 'error lists the supported modes');
    my ($profile_exit, $profile_stdout, $profile_errors) = run_cli(
        $^X, @perl_cli, '--saspy-cfgname', 'winlocal', '--oda-macro-loading', 'full');
    isnt($profile_exit, 0, 'local SAS rejects the ODA-only switch');
    like($profile_errors, qr/requires the oda SASPy profile/, 'error identifies the required profile');
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = '1';
    my ($exit, $stdout) = run_cli($^X, @perl_cli, '--oda-macro-loading', 'none');
    is($exit, 0, 'none mode accepted');
    like($stdout, qr/^SAS OnDemand macro loading: none \(SAS_ODA_AUTOLOAD_MACROS=0\)/m,
        'none overrides inherited full loading');
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = '0';
    local $ENV{SAS_ODA_MACRO_LOADING} = 'none';
    my $runner = MacroLoadingRunner->new(local_macro_dir => $library, batch_dependencies => 1);
    my ($submitted, $logs) = $runner->_process_dependencies($parent_call);
    is_deeply($runner->{uploaded}, [qw(parent.sas outer.sas)], 'explicit includes are still staged');
    unlike($logs, qr/targeted remote macro loader|autocall setup/i, 'none leaves macro selection to the program');
    unlike($submitted, qr/qa_helper\.sas/, 'none does not inject a local macro overlay');
};

subtest '04 nested explicit include stages the external helper exactly once' => sub {
    my $runner = MacroLoadingRunner->new(local_macro_dir => $library, batch_dependencies => 1);
    my ($submitted, $logs) = $runner->_process_dependencies($parent_call);
    is_deeply($runner->{uploaded}, [qw(parent.sas outer.sas qa_helper.sas)],
        'the nested source and repeated helper call produce one upload per source');
    like($runner->{source_by_name}{'outer.sas'}, qr{%include '/test-sas-home/parent\.sas'},
        'the nested literal include is rebased to the staging directory');
    like($submitted, qr{%include "/test-sas-home/qa_helper\.sas";\s*%include '/test-sas-home/outer\.sas'; %qa_parent;},
        'the helper is available before the original parent call');
    like($logs, qr/targeted remote macro loader for: qa_oda_leaf/, 'only the missing leaf needs remote lookup');
};

subtest '05 a helper defined in an explicit include takes precedence' => sub {
    my $runner = MacroLoadingRunner->new(local_macro_dir => $library, batch_dependencies => 1);
    my ($submitted, $logs) = $runner->_process_dependencies(qq{%include '$programs/explicit.sas'; $parent_call});
    is_deeply($runner->{uploaded}, [qw(explicit.sas parent.sas outer.sas)],
        'the fallback file is not staged over the explicitly selected definition');
    like($submitted, qr{%include '/test-sas-home/explicit\.sas'; %include '/test-sas-home/outer\.sas';},
        'explicit include order is preserved');
    unlike($logs, qr/qa_oda_leaf/, 'unused replacement introduces no dependency');
};

subtest '06 runtime include operands remain in the submitted program' => sub {
    my $runner = MacroLoadingRunner->new(local_macro_dir => $library, batch_dependencies => 1);
    my $code = q{%include "&runtime_dir/dynamic.sas";};
    my ($submitted) = $runner->_process_dependencies($code);
    is($submitted, $code, 'macro-variable operand is left for SAS');
    is_deeply($runner->{uploaded} // [], [], 'no speculative upload');
};

subtest '07 targeted remote lookup supports legacy spelling and preserves autocall order' => sub {
    my $runner = MacroLoadingRunner->new(local_macro_dir => $library, batch_dependencies => 1);
    my ($submitted, $logs) = $runner->_process_dependencies('%QaMixedCase;');
    like($submitted, qr/options append=\(sasautos=.*?\).*?wanted='QaMixedCase\.sas'/s,
        'add ODA Macros after existing autocall libraries before processing the source');
    like($submitted, qr/do phase=1 to 2;.*?upcase\(trim\(entry\)\)=upcase\(trim\(wanted\)\)/s,
        'check exact spelling before folded filenames');
    like($submitted, qr/ERROR: Ambiguous case-insensitive macro filename/, 'ambiguity is surfaced');
    unlike($submitted, qr/%sysmacexist\(QaMixedCase\) %then %return/, 'targeted selection can refresh a compiled source');
    like($logs, qr/targeted remote macro loader for: QaMixedCase/, 'only the named macro is requested');
};

subtest '08 full-mode fallback reuses a compiled macro before lookup' => sub {
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = '1';
    my $runner = MacroLoadingRunner->new(local_macro_dir => $library, batch_dependencies => 1);
    my ($submitted, $logs) = $runner->_process_dependencies('%Del_Dir_Recursive;');
    like($submitted, qr/%if %sysmacexist\(Del_Dir_Recursive\) %then %return;\s*data _null_;/,
        'compiled check precedes directory scanning');
    like($submitted, qr/%if not %sysmacexist\(Del_Dir_Recursive\) %then %put ERROR:/,
        'missing required macro still reports a SAS error');
    like($logs, qr/Using colocated importallmacros_ue bootstrap/, 'fall back alongside the full import');
    is_deeply(SAS_Source_Analysis::analyze_source($submitted)->{findings}, [], 'generated SAS passes structural preflight');
};

subtest '09 Windows delegates helper calls to its configured autocall library' => sub {
    local $ENV{SASPY_CFGNAME} = 'winlocal';
    local $ENV{SAS_LOCAL_MACRO_DIR} = $library;
    my $runner = MacroLoadingRunner->new(local_macro_dir => $library, batch_dependencies => 1);
    my ($submitted) = $runner->_process_dependencies($parent_call);
    is_deeply($runner->{uploaded}, [qw(parent.sas outer.sas)], 'only the explicitly included sources are staged');
    unlike($submitted, qr/_mcp4sas_oda_autocall|wanted='qa_helper\.sas'/, 'Windows receives no ODA lookup');
};

subtest '10 installed native Python CLI plans the same explicit ODA modes' => sub {
    for my $mode (qw(targeted full)) {
        local $ENV{SAS_ODA_AUTOLOAD_MACROS} = $mode eq 'targeted' ? '1' : '0';
        my ($exit, $stdout, $stderr) = run_cli($python, 'run_sas_codes_or_files_in_ODA.py',
            '--dry-run', '--code', '%put TEST;', '--saspy-cfgname', 'oda', '--oda-macro-loading', $mode);
        is($exit, 0, "native $mode dry run succeeds") or diag($stderr);
        next if $exit;
        my $report = eval { decode_json($stdout) };
        ok($report, 'native dry run returns JSON') or diag($@);
        next unless $report;
        is($report->{oda_macro_loading}, $mode, 'explicit mode overrides the environment');
        my @bootstrap = grep { m{(?:^|[\\/])importallmacros_ue\.sas\z} } @{$report->{dependencies}{uploads}};
        is(scalar @bootstrap, $mode eq 'full' ? 1 : 0, 'plan stages the full bootstrap only when selected');
    }
};

done_testing(10);
