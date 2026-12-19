#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use lib $Bin, "$Bin/../../MCPDeps";
use Test::More;
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use JSON::PP qw(decode_json);
use SAS_Macro_Cases;
use SAS_ODA_Macro_Work;
use SAS_Sample_Audit;
use SAS_Source_Analysis;

my $catalog = do "$Bin/cases_round11.pl" or die "$@ $!";
is(scalar @$catalog, 500, '500 executable programs');
open my $fh, '<:raw', "$Bin/results_round11.json" or die $!;
my $report = decode_json(do { local $/; <$fh> });
close $fh;
is(scalar @{$report->{cases}}, 500, '500 live results recorded');
my (%seen, %family);
my (@bad, @changed);
for my $n (0..$#$catalog) {
    my $case = $catalog->[$n];
    my ($id, $macro, $source) = @$case{qw(id macro source)};
    my $live = $report->{cases}[$n];
    push @changed, $id unless $live->{id} eq $id && $live->{macro} eq $macro
        && $live->{source_sha256} eq sha256_hex($source)
        && $live->{expected_sha256} eq sha256_hex($case->{expected})
        && $live->{status} eq 'pass';
    ++$family{$macro};
    push @bad, $id if $id ne 'ML'.(4101+$n)
        || $seen{SAS_Sample_Audit::fingerprint($source)}++
        || $source !~ /%\Q$macro\E\(/i
        || $source !~ /MCP4SAS_LIBRARY_PASS=\Q$id\E'/
        || $source =~ /\@id\@|%include\b|%macro\b/i
        || @{SAS_Source_Analysis::analyze_source($source)->{findings}};
}
is_deeply(\@bad, [], 'distinct bodies, sequential IDs, valid macro calls and result checks');
is_deeply(\@changed, [], 'programs and expectations match the verified Windows run');
is(scalar keys %family, 25, '25 primary autocall macros');
is_deeply([sort values %family], [(20)x25], '20 inputs for each macro');

open my $comparison_file, '<:raw', "$Bin/results_round11_comparison.json" or die $!;
my $comparison = decode_json(do { local $/; <$comparison_file> });
close $comparison_file;
is($comparison->{macro_files}, scalar keys %{$report->{macro_file_sha256}}, 'same macro library size');
is(scalar keys %{$comparison->{runs}}, 6, 'three entry points on two systems');
for my $runner (qw(perl-mcp python-files python-script)) {
    my $other = $runner eq 'perl-mcp' ? 'inline' : 'stdin';
    for my $profile (qw(winlocal_com oda)) {
        my $key = "$runner/$profile";
        my $run = $comparison->{runs}{$key};
        ok($run && $run->{verified} == @$catalog && ($run->{sas_errors} // '') eq '0'
            && $run->{input_modes}{file} > 0 && $run->{input_modes}{$other} > 0
            && $run->{input_modes}{file} + $run->{input_modes}{$other} == @$catalog,
            "$key verified the entire catalog with both input methods");
    }
}

my $batch = [ {id=>'ML4101'}, {id=>'ML4102'} ];
my $markers = "MCP4SAS_LIBRARY_PASS=ML4101\r\nMCP4SAS_LIBRARY_PASS=ML4102\r\n";
sub accepted {
    my ($log,$status,$exit,$failure) = @_;
    my $response = {isError=>$failure, structuredContent=>{status=>$status,exit_code=>$exit}};
    return SAS_Macro_Cases::batch_evidence($response,$log,$batch)->{clean};
}
ok(accepted($markers,'COMPLETE',0), 'one marker per requested case in a clean job');
ok(!accepted($markers,'FAILED',1), 'markers cannot rescue a failed job');
ok(!accepted($markers,'RUNNING',0), 'poll until completion');
ok(!accepted($markers,'COMPLETE',undef), 'require exit status');
ok(!accepted($markers,'COMPLETE',0,1), 'MCP error flag wins');
ok(!accepted($markers."  ERROR 22-322: syntax error\n",'COMPLETE',0), 'reject SAS error after final marker');
ok(!accepted($markers.$markers,'COMPLETE',0), 'reject duplicate markers');
ok(!accepted($markers."MCP4SAS_LIBRARY_PASS=ML9999\n",'COMPLETE',0), 'reject unexpected case');
ok(!accepted("17 put '$markers';\n",'COMPLETE',0), 'echoed program cannot pass');
ok(!accepted("MCP4SAS_LIBRARY_PASS=ML4101\n",'COMPLETE',0), 'reject partial log');
ok(accepted("WARNING: advisory\n".$markers,'COMPLETE',0), 'preserve SAS warning severity');

my $status = {runtime=>'python', state=>'completed', complete=>1, success=>1, exit_code=>0};
my $result = {runtime=>'python', exit_code=>0, diagnostics=>{exit_code=>0}};
ok(SAS_Macro_Cases::python_evidence($status,$result,0), 'Python CLI and both job files agree');
ok(!SAS_Macro_Cases::python_evidence($status,$result,1), 'reject a failed Python process');
ok(!SAS_Macro_Cases::python_evidence({%$status,complete=>0},$result,0), 'reject unfinished status');
ok(!SAS_Macro_Cases::python_evidence({%$status,exit_code=>1},$result,0), 'status exit code matters');
ok(!SAS_Macro_Cases::python_evidence($status,{%$result,exit_code=>1},0), 'result exit code matters');
ok(!SAS_Macro_Cases::python_evidence($status,{%$result,diagnostics=>{}},0), 'reject missing diagnostic exit code');
ok(!SAS_Macro_Cases::python_evidence($status,{%$result,error=>'transport'},0), 'reject transport errors');
ok(!SAS_Macro_Cases::log_evidence(0,$markers,$batch)->{clean}, 'markers cannot rescue a failed Python run');

my $dir = tempdir(CLEANUP => 1);
mkdir "$dir/unused.sas" or die $!;
my $defs = { 'Entry.sas' => '%macro entry; %helper(); %mend;',
             'HELPER.sas' => '%macro helper; %put ready; %mend;' };
for my $file (keys %$defs) {
    open my $out, '>:raw', "$dir/$file" or die $!;
    print {$out} $defs->{$file};
    close $out or die $!;
}
my $index = SAS_ODA_Macro_Work::library_index($dir);
my $needed = SAS_ODA_Macro_Work::sources_for_cases($index, [{macro=>'entry'}]);
is_deeply([sort keys %$needed],[qw(entry helper)],'read only the selected autocall and its nested helper');
eval { SAS_ODA_Macro_Work::sources_for_cases($index, [{macro=>'unused'}]) };
like($@,qr/Missing required autocall source/,'reject a directory named like a SAS file before reading');
done_testing;
