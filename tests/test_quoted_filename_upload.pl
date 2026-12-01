#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/../MCPDeps";
use SAS_ODA_Runner;
use Test::More;
use File::Temp qw(tempfile);
for my $persistent (0,1) {
    my ($action,$payload);
    no warnings 'redefine';
    local *SAS_ODA_Runner::_run_nonpersistent_python_action=sub {
        ($action,$payload)=@_;
        return {status=>'ok',value=>{uploads=>[{remote_path=>q{/home/user/author's file.sas}}]}};
    };
    my $runner=bless {persistent=>$persistent,session_id=>'test'},'SAS_ODA_Runner';
    is($runner->upload(q{/tmp/author's file.sas},{skip_if_same=>0}),q{/home/user/author's file.sas},'quoted destination preserved');
    is($action,'bulk_transfer','both session modes use archive transfer');
    is($payload->{uploads}[0]{local_path},q{/tmp/author's file.sas},'original local path preserved');
    is($payload->{uploads}[0]{skip_if_same},0,'explicit refresh retained');
}
{
    my ($first, $first_path) = tempfile(UNLINK => 1);
    my ($second, $second_path) = tempfile(UNLINK => 1);
    truncate $first, 175_000_000 or die $!;
    truncate $second, 178_640_315 or die $!;
    close $first or die $!;
    close $second or die $!;
    my $payload = { uploads => [{local_path => $first_path}, {local_path => $second_path}] };
    local $ENV{SAS_ODA_UPLOAD_TIMEOUT_BASE_SECONDS} = 300;
    local $ENV{SAS_ODA_UPLOAD_TIMEOUT_SECONDS_PER_MB} = 10;
    local $ENV{SAS_ODA_SESSION_UPLOAD_TIMEOUT_SECONDS} = 0;
    local $ENV{SAS_ODA_RUN_TIMEOUT_SECONDS} = 3600;
    local $ENV{SAS_ODA_PERSISTENT_DIRECT_UPLOAD_THRESHOLD_BYTES} = 10 * 1024 * 1024;
    local $ENV{SAS_ODA_FORCE_DIRECT_UPLOAD};
    delete $ENV{SAS_ODA_FORCE_DIRECT_UPLOAD};
    is(SAS_ODA_Runner::bulk_upload_timeout_seconds($payload, 3600), 3680,
       'aggregate 353 MB upload receives the validated size-based allowance');
    is(SAS_ODA_Runner::bulk_upload_timeout_seconds($payload, 0), 0,
       'an unlimited outer timeout stays unlimited');
    is(SAS_ODA_Runner::bulk_upload_timeout_seconds({downloads => [{}]}, 3600), 3600,
       'download-only timeout is unchanged');
    {
        local $ENV{SAS_ODA_SESSION_UPLOAD_TIMEOUT_SECONDS} = 7200;
        is(SAS_ODA_Runner::bulk_upload_timeout_seconds($payload, 3600), 7200,
           'the wrapper allows the configured upload timeout');
    }

    my $runner = bless {persistent => 1, session_id => 'test'}, 'SAS_ODA_Runner';
    my $direct_calls = 0;
    no warnings 'redefine';
    local *SAS_ODA_Runner::_run_nonpersistent_python_action = sub {
        my ($action, $request) = @_;
        is($action, 'bulk_transfer', 'large persistent upload uses direct bulk transfer');
        is($request, $payload, 'complete upload manifest reaches the direct helper');
        ++$direct_calls;
        return {status => 'ok', value => {uploads => []}};
    };
    local *SAS_ODA_Runner::_call_persistent_session_server = sub {
        return {status => 'ok', value => {uploads => [], persistent => 1}};
    };
    is_deeply($runner->transfer_many($payload), {uploads => []}, 'direct result is returned');
    is($direct_calls, 1, 'large file manifest is submitted exactly once');
    local $ENV{SAS_ODA_FORCE_DIRECT_UPLOAD} = 0;
    is($runner->transfer_many($payload)->{persistent}, 1, 'explicit persistent transport remains available');
}
done_testing();
