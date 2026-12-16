use strict;use warnings;use FindBin;use Test::More;
use IPC::Open3 qw(open3);
use Symbol qw(gensym);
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
done_testing();
