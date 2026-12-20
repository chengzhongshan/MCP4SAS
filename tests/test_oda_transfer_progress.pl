#!/usr/bin/env perl
# No SAS credentials or network access. Exercise the real progress frames with
# a simulated SASPy connection, including samples that arrive out of order.
use strict;
use warnings;
use FindBin qw($Bin);
use IPC::Open3;
use Symbol qw(gensym);
use JSON::PP qw(encode_json);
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
