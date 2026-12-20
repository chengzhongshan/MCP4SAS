#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use File::Temp qw(tempdir);
use JSON::PP qw(encode_json decode_json);
use Test::More;

# Exercise the shipped Python harness functions using small, temporary logs.
# No server, SAS installation, network access or account is required.
my $python = $ENV{PIPELINE_PYTHON_BIN} || 'python';
chdir "$Bin/.." or die $!;
my $tmp = tempdir('SAS_Output_audit_XXXXXXXX', DIR => '.', CLEANUP => 1);
my $seq = 0;
sub attempt {
    my ($target, $ids, $passed) = @_;
    my $path = "$tmp/attempt ".++$seq;
    mkdir $path or die $!;
    my $label = $ids->[0] . '_' . $ids->[-1];
    open my $out, '>:raw', "$path/results.json" or die $!;
    print $out encode_json({ target => $target, runtime => 'python',
        collection => 'library_workflows500', batches => [{label => $label}],
        cases => [map { {id => $_, passed => $passed, batch => $label} } @$ids] });
    close $out or die $!;
    return $path;
}
my $first = attempt('winlocal', [qw(V6001 V6002)], 1);
my $later = attempt('winlocal', [qw(V6001 V6002)], 0);
my $part = attempt('winlocal', ['V6001'], 1);
my $oda = attempt('oda', [qw(V6001 V6002)], 1);
my $adapter = <<'PY';
import sys,json
from pathlib import Path
sys.path.insert(0,'tests')
from run_new_workflows import workflow_paths, workflow_header
from audit_new_workflow_results import select_attempts
def summarize(*paths):
    try:
        return [[len(replaced),[c['passed'] for c in run['cases']]] for _,run,replaced in select_attempts(paths,True)]
    except ValueError as exc:
        return str(exc)
first,last,part,other=map(Path,sys.argv[1:])
print(json.dumps([workflow_paths('NEW_WORKFLOW_OUT=C:\\SAS Temporary Files\\Job 1\r\nNOTE: done','OUT'),
                  [workflow_header(p) for p in ('winlocal','winlocal_com','oda')],
                  summarize(first,last),summarize(first,part),summarize(first,other)]))
PY
open my $pipe,'-|',$python,'-c',$adapter,$first,$later,$part,$oda or die $!;
my $body = do { local $/; <$pipe> };
ok(close($pipe),'test driver completed') or BAIL_OUT('Cannot call the workflow auditor');
my ($paths,$headers,$newest,$limited,$separate) = @{decode_json($body)};
is_deeply($paths,['C:/SAS Temporary Files/Job 1'],'a WORK path with spaces remains intact');
like($_,qr/libname sasuser .*pathname\(work\)/i,'Windows test exports use a private SASUSER catalog')
    for @$headers[0,1];
unlike($headers->[2],qr/libname sasuser/i,'ODA retains its own catalog');
is_deeply($newest,[[1,[]],[0,[0,0]]],'a later failure cannot be masked by an earlier pass');
like($limited,qr/Rerun every case/,'partial replacement of a batch is rejected');
is_deeply($separate,[[0,[1,1]],[0,[1,1]]],'a different target never supersedes a run');
done_testing;
