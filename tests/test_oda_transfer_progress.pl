#!/usr/bin/env perl
# No SAS credentials or network access. Exercise the real progress frames with
# a simulated SASPy connection, including samples that arrive out of order.
use strict;
use warnings;
use FindBin qw($Bin);
use IPC::Open3;
use Symbol qw(gensym);
use JSON::PP qw(encode_json decode_json);
use lib "$Bin/../MCPDeps";
use SAS_ODA_Runner;
use Test::More;

chdir "$Bin/.." or die $!;
my $python = $ENV{PIPELINE_PYTHON_BIN} || 'python';
my $total = 10 * 1024 * 1024;
my @cases = (
    ['upload',   $total,   'ok',     [0,25,75,100]],
    ['download', $total,   'ok',     [0,25,75,100]],
    ['download', $total,   'replace',[0,25,75,100]],
    ['download', $total,   'short',  [0,25,75]],
    ['upload',   $total,   'short',  [0,25,75]],
    ['upload',   $total,   'denied', [0,100]],
    ['upload',   $total-1, 'ok',     []],
    ['download', $total,   'off',    []],
);
# Small adapter exposes the Python-only file API to this Perl test. It writes
# the actual formatted bar on stderr and only the transfer outcome on stdout.
my $adapter = <<'PY';
import sys, json, tempfile, os, threading
from unittest.mock import Mock
sys.modules['saspy'] = Mock()
from MCP4SAS_Use_Python.backend import session_backend as backend, sas_archive_transfer as archive
from MCP4SAS_Use_Python.transport import display_transfer_progress

direction, total, mode, samples = json.load(sys.stdin)
done = threading.Event()
def monitor(*args, report, **kwargs):
    if mode == 'replace':
        report(os.path.getsize(args[0]))  # Previous download before SASPy truncates it.
    for amount in samples:
        report(amount)
    done.set()
backend.poll_local_file_progress = monitor
if mode == 'denied':
    backend.open_sas_session = Mock(side_effect=OSError('unavailable'))
else:
    backend.poll_remote_upload_progress = monitor
conn = Mock()
conn.sendall.side_effect = lambda frame: display_transfer_progress(json.loads(frame[8:]))
track = lambda *args: backend.transfer_progress(conn,*args)
with tempfile.TemporaryDirectory() as folder:
    name = os.path.join(folder,'input.csv')
    size = total - (mode == 'short')
    def transfer(*args, **kwargs):
        if mode not in ('off','denied') and total >= 10*1024*1024:
            done.wait(3)
        if mode == 'replace':
            with open(name,'wb') as target:
                target.truncate(size)
        return {'Success':True}
    fake = Mock(upload=transfer, download=transfer)
    session = archive.ArchiveSession(fake, '/home/test', lambda path:dict(exists=True,size=size),
                                     None if mode == 'off' else track)
    with open(name,'wb') as target:
        target.truncate(3*total//4 if mode=='replace' else total if direction=='upload' else size)
    try:
        if direction == 'upload':
            session.cache['/home/test/input.csv'] = dict(exists=True,size=0)
            archive.upload_file(name,session)
        else:
            archive.download_file('~/input.csv',name,session,total)
        print('true')
    except OSError:
        print('false')
PY
for my $case (@cases) {
    my ($direction,$size,$mode,$want) = @$case;
    subtest "$direction $size $mode" => sub {
        my $err = gensym();
        my $pid = open3(my $in,my $out,$err,$python,'-c',$adapter);
        print $in encode_json([$direction,$size,$mode,[0,$total/4,$total/4,1,3*$total/4,$total]]);
        close $in;
        my $body = do { local $/; <$out> // '' };
        my $bar = do { local $/; <$err> // '' };
        waitpid($pid,0);
        is($?,0,'adapter completed') or diag $bar;
        is($body =~ s/\s+\z//r, $mode eq 'short' ? 'false' : 'true','clean stdout and correct transfer status');
        my @pct = $bar =~ /^\Q$direction\E progress \[input\.csv\] \[[#-]{24}\]\s+(\d+)%/gmi;
        is_deeply([map {0+$_} @pct],$want,'only measured, increasing percentages on stderr') or diag $bar;
        unlike($bar,qr{[/\\]home[/\\]|[/\\]test[/\\]},'only the basename is displayed');
        like($bar,qr{10,485,760/10,485,760 bytes},'final byte count') if @$want && $want->[-1]==100;
    };
}
subtest 'Perl upload pollers leave the two endpoints to the caller' => sub {
    # Isolate the actual monitor functions, including the fallback server
    # embedded in the Perl runner. A slow probe may finish after shutdown.
    my @functions;
    for my $file (qw(MCPDeps/SAS_ODA_Runner.pm MCPDeps/sas_oda_session_server.py)) {
        open my $source,'<:raw',$file or die $!;
        my $text=do {local $/; <$source>};
        push @functions,$text =~ /^(def _?poll_remote_upload_progress\([^\n]*\n(?:[ \t]+[^\n]*\n|\r?\n)*)/mg;
    }
    is(scalar @functions,3,'direct, embedded and standalone upload monitors');
    my $driver=<<'PY';
import json,sys
from unittest.mock import Mock
for source in json.load(sys.stdin):
    samples=iter([0,250,250,100,750,1000,990])
    stop=Mock()
    stop.is_set.return_value=False
    def info(*args):
        value=next(samples)
        if value==990:
            stop.is_set.return_value=True
        return {'size':value}
    seen=[]
    def progress(label,size,total,done=False):
        seen.append(size)
    ns=dict(open_sas_session=Mock(),_open_sas_session=Mock(),run_fileinfo=info,
            print_upload_progress=progress,_print_upload_progress=progress)
    exec(source,ns)
    if '_poll_remote_upload_progress' in ns:
        ns['_poll_remote_upload_progress']('input.csv',1000,stop,'upload')
    else:
        ns['poll_remote_upload_progress']('test','input.csv',1000,stop,'upload')
    print(json.dumps(seen))
PY
    my $pid=open3(my $in,my $out,my $err=gensym(),$python,'-c',$driver);
    print $in encode_json(\@functions);
    close $in;
    my @samples=map {decode_json($_)} <$out>;
    my $message=do {local $/; <$err> // ''};
    waitpid($pid,0);
    is($?,0,'pollers ran with simulated metadata') or diag $message;
    is_deeply(\@samples,[[250,750],[250,750],[250,750]],'ignore duplicate, decreasing, final and late samples');
};
subtest 'persistent Perl bulk downloads report measured and verified progress' => sub {
    # Run the same bulk transfer helper as the Perl session server. Wait for
    # its monitor to observe a partial file before completing the fake copy.
    my $driver = <<'PY';
import json, os, tempfile, threading
from MCPDeps.sas_archive_transfer import transfer_many
total=10*1024*1024
class Fake:
    def download(self,local,remote,overwrite):
        with open(local,'wb') as dest:
            dest.truncate(size//2)
            if mode in ('ok','short'):
                assert sampled.wait(5), 'monitor missed partial copy'
            dest.truncate(size-1 if mode=='short' else size)
        return {'Success':True}
with tempfile.TemporaryDirectory() as folder:
    path=os.path.join(folder,'input.csv')
    for mode,size in [('ok',total),('short',total),('small',total-1),('off',total)]:
        events=[]
        sampled=threading.Event()
        def notify(event):
            events.append(event)
            if event['bytes']==size//2:
                sampled.set()
        manifest={'downloads':[dict(remote_path='~/input.csv',local_path=path)]}
        try:
            transfer_many(Fake(),manifest,'/home/test',lambda p:dict(exists=True,size=size),
                          progress=None if mode=='off' else notify)
            assert mode!='short'
        except OSError as exc:
            assert mode=='short' and 'size mismatch' in str(exc)
        print(json.dumps(events))
PY
    open my $pipe,'-|',$python,'-c',$driver or die $!;
    my @frames=map {decode_json($_)} <$pipe>;
    ok(close($pipe),'bulk transfers completed and short file was rejected')
        or BAIL_OUT('Cannot test Perl bulk download');
    my @expected=([0,50,100],[0,50],[],[]);
    is(scalar @frames,4,'success, short copy, below cutoff, disabled');
    for my $index (0..3) {
        my $stderr='';
        {
            local *STDERR;
            open STDERR,'>',\$stderr or die $!;
            for my $frame (@{$frames[$index]}) {
                is($frame->{status},'progress','progress frame');
                is($frame->{kind},'transfer','file transfer, separate from a SAS job heartbeat');
                SAS_ODA_Runner::_display_download_progress($frame);
            }
        }
        my @pct=$stderr =~ /^Download progress \[input\.csv\] \[[#-]{24}\]\s+(\d+)%/gm;
        is_deeply([map {0+$_} @pct],$expected[$index],"download percentages in scenario $index");
        like($stderr,qr/10,485,760\/10,485,760 bytes/,'verified byte count') if $index==0;
    }
};
subtest 'CLI defaults, JSON output and profile selection' => sub {
    my $cli = <<'PY';
import io, json, os, tempfile
from contextlib import redirect_stdout
from functools import partial
from unittest.mock import Mock, patch
from MCP4SAS_Use_Python import cli, runner

fake = Mock()
fake.call.return_value = {'value': {'downloads': []}}
factory = partial(runner.Runner, backend_factory=lambda **kw: fake)
with tempfile.TemporaryDirectory() as folder, patch.object(runner, 'Runner', factory), patch.dict(os.environ, {}, clear=False):
    os.environ.pop('SASPY_CFGFILE', None)
    os.environ.pop('SAS_LOCAL_MACRO_DIR', None)
    for profile, flags in [('oda', []), ('oda', ['--no-transfer-progress']),
                           ('oda', ['--json']), ('oda', ['--json', '--transfer-progress']),
                           ('winlocal', ['--transfer-progress'])]:
        fake.reset_mock()
        with redirect_stdout(io.StringIO()) as output:
            rc = cli.main(['--download-file', '~/input.csv', '--output-prefix', folder,
                           '--saspy-cfgname', profile, '--no-open-html', *flags])
        assert rc == 0 and fake.call.call_count == 1, output.getvalue()
        if '--json' in flags:
            assert json.loads(output.getvalue())['exit_code'] == 0
        print(int(fake.call.call_args.kwargs['payload']['transfer_progress']))
PY
    open my $pipe, '-|', $python, '-c', $cli or die $!;
    my @flags = <$pipe>;
    ok(close($pipe), 'CLI completed with a simulated backend');
    s/\s+\z// for @flags;
    is_deeply(\@flags,[1,0,0,1,0], 'default on for ODA, optional in JSON, off for local SAS');
};
done_testing;
