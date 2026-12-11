#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/../MCPDeps";
use SAS_ODA_Runner;
use SAS_Local_Home;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use JSON::PP qw(encode_json);
use Encode qw(encode_utf8);

my %persistent_home=(persistent=>1, session_id=>'mc', profile=>'winlocal',cfgfile=>'config.py');
my $stable=SAS_Local_Home::default_home(%persistent_home,output_dir=>'SAS_Output_RandID_1');
is(SAS_Local_Home::default_home(%persistent_home,output_dir=>'SAS_Output_RandID_2'),$stable,
   'persistent HOME does not change with output directory');
isnt(SAS_Local_Home::default_home(%persistent_home,session_id=>'other'),$stable,'different sessions use different default HOME');
isnt(SAS_Local_Home::default_home(%persistent_home,profile=>'linuxlocal'),$stable,'different profiles use different default HOME');
isnt(SAS_Local_Home::default_home(%persistent_home,cfgfile=>'other.py'),$stable,'different config files use different default HOME');
is(SAS_Local_Home::default_home(%persistent_home,persistent=>0,output_dir=>'one-shot'),'one-shot','one-shot default is unchanged');
is(SAS_Local_Home::default_home(persistent=>1,output_dir=>'without-session'),'without-session','no session keeps output-directory default');
unlike(SAS_Local_Home::default_home(%persistent_home,session_id=>'../../bad name'),qr/\.\.|bad name/,'session cannot introduce traversal into default HOME');

my $home='E:/SAS files';
like(SAS_Local_Home::windows_autocall_code(q{E:/O'Brien & Macros}),
    qr/insert=\(sasautos='E:\/O''Brien & Macros'\)/, 'Windows autocall path is a SAS literal');
{
    my $macro_library = tempdir('sas macros XXXX', TMPDIR => 1, CLEANUP => 1);
    open my $macro, '>', File::Spec->catfile($macro_library, 'cached_example.sas') or die $!;
    print {$macro} '%macro cached_example;%mend;';
    close $macro;
    my ($bootstrap_calls, $submitted, $autoload) = (0, '', '');
    no warnings 'redefine';
    local *SAS_ODA_Runner::_ensure_remote_macro_bootstrap_helper = sub { ++$bootstrap_calls; return '' };
    local *SAS_ODA_Runner::_run_nonpersistent_sas_logic_via_python = sub {
        ($submitted) = @_;
        $autoload = $ENV{SAS_ODA_AUTOLOAD_MACROS};
        return {status => 'ok', log => 'NOTE: test', lst => ''};
    };
    local $ENV{SASPY_CFGNAME} = 'winlocal';
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = 1;
    local $ENV{SAS_LOCAL_MACRO_DIR} = $macro_library;
    local $ENV{SAS_ODA_STATUS_FILE} = '';
    my $runner = SAS_ODA_Runner->new(open_html => 0);
    my $code = '%cached_example;';
    $runner->run_code($code);
    like($submitted, qr/insert=\(sasautos=/, 'available Windows folder is registered');
    unlike($submitted, qr/filename.*url/i, 'no targeted download injected for the Windows library');
    is($autoload, 0, 'available Windows folder disables global bootstrap');
    is($bootstrap_calls, 0, 'no bootstrap helper connection for available library');

    $ENV{SAS_LOCAL_MACRO_DIR} = File::Spec->catdir($macro_library, 'missing');
    $ENV{SAS_ODA_AUTOLOAD_MACROS} = 0;
    $runner->run_code($code);
    is($autoload, 1, 'missing Windows folder enables the fallback bootstrap');
    is($bootstrap_calls, 1, 'fallback checks the bootstrap helper once');
    unlike($submitted, qr/insert=\(sasautos=/, 'missing folder is not added to SASAUTOS');
}
is(SAS_Local_Home::expand_code_paths(q{libname x '~'; filename f "~/a.txt";},$home),
   q{libname x 'E:/SAS files'; filename f "%superq(PIPELINE_SAS_HOME)/a.txt";},
   'quoted directory and child paths expand for local SAS');
is(SAS_Local_Home::expand_code_paths(q{filename f '~\a.txt';},$home),
   q{filename f 'E:/SAS files\a.txt';},'Windows child separator is supported');
my $untouched="/* filename f '~/comment'; */\ndata x; input x \$30.;\ndatalines;\n'~/record'\n;\nrun;";
is(SAS_Local_Home::expand_code_paths($untouched,$home),$untouched,'comments and inline records remain unchanged');
is(SAS_Local_Home::expand_code_paths(q{filename f '~user/a'; x='a~';},$home),
   q{filename f '~user/a'; x='a~';},'only a leading home shorthand is expanded');
my $separator_code = q{proc sql; select name into :names separated /* delimiter */ by '~' from sashelp.class; quit;}
    . q{data work.a; infile datalines dsd dlm='~'; input a $ b $; run;}
    . q{data _null_; x=CaTx(/* delimiter */ '~', 'a', 'b'); y=catx("~/", 'a', 'b'); run;}
    . q{filename f '~/report.txt';};
my $separator_expected = $separator_code;
$separator_expected =~ s{~/report\.txt}{E:/SAS files/report.txt};
is(SAS_Local_Home::expand_code_paths($separator_code,$home),$separator_expected,
   'SQL, DLM, and CATX separators stay literal next to a HOME filename');
is(SAS_Local_Home::expand_code_paths(q{filename f '~/a';},''),q{filename f '~/a';},'ODA code remains unchanged without local home');
is(SAS_Local_Home::expand_code_paths(q{libname x '~';},q{E:/O'Brien}),q{libname x 'E:/O''Brien';},'apostrophes are escaped in SAS literals');
is(SAS_Local_Home::expand_code_paths(q{filename f "%sysfunc(pathname(HOME))/a";},$home),
   q{filename f "%sysfunc(pathname(HOME))/a";},'dynamic HOME expressions remain executable');

my $python=$ENV{PIPELINE_PYTHON_BIN} || 'python3';
my $dir=tempdir('local sas home XXXX',TMPDIR=>1,CLEANUP=>1);
my $script=File::Spec->catfile($dir,'test home.py');
open my $fh,'>',$script or die $!;
print {$fh} "import os, sys, runpy\n", SAS_Local_Home::python_setup(), <<'PY';
class Session:
    def __init__(self, host=None):
        self._io=type('IO',(),{'sascfg':type('Config',(),{'iomhost':host})()})()
        self.calls=[]
    def submit(self, code, **kwargs):
        assert kwargs == {'results':'text'}, 'setup must not generate HTML'
        self.calls.append(code)
        return {'LOG':'NOTE: configured'}
s=Session()
configure_local_home(s,sys.argv[1])
assert s._pipeline_local_home==sys.argv[1].replace('\\','/')
assert 'filename HOME ' in s.calls[0] and 'PIPELINE_SAS_HOME' in s.calls[0]
configure_local_home(s,sys.argv[1])
assert len(s.calls)==1
for bad in ['relative/missing', os.path.join(sys.argv[1],'does not exist')]:
    try: configure_local_home(s,bad)
    except ValueError: pass
    else: raise AssertionError('invalid home accepted')
try: configure_local_home(Session(['remote.example']),sys.argv[1])
except ValueError: pass
else: raise AssertionError('remote connection accepted')
cfg=runpy.run_path(sys.argv[2])
assert 'linuxlocal' in cfg['SAS_config_names']
assert cfg['linuxlocal']['saspath'] and 'iomhost' not in cfg['linuxlocal']
assert isinstance(cfg['linuxlocal']['options'],list)
print('Local HOME setup and Linux STDIO profile contracts passed; no Linux SAS launched')
PY
open my $runner_fh,'<',File::Spec->catfile($Bin,'..','MCPDeps','SAS_ODA_Runner.pm') or die $!;
my $runner_source=do {local $/; <$runner_fh>}; close $runner_fh;
my ($one_shot_factory)=$runner_source =~ /(def _iter_saspy_cfg_names\(\):.*?)(?=def _format_elapsed)/s;
my ($persistent_factory)=$runner_source =~ /(def iter_saspy_cfg_names\(\):.*?)(?=def log_event)/s;
die 'Missing SASPy session factories' unless $one_shot_factory && $persistent_factory;
for my $factory ([$one_shot_factory,'_open_sas_session'],[$persistent_factory,'open_sas_session']) {
    print {$fh} 'factory_source=',encode_json($factory->[0]),"\n",'factory_name=',encode_json($factory->[1]),"\n",<<'PY';
os.environ['SASPY_CFGNAME']='linuxlocal'
os.environ['SASPY_CFGFILE']=sys.argv[2]
calls=[]
def fake_session(**kwargs):
    calls.append(kwargs)
    return 'linux-stdio-fixture'
ns={'os':os,'saspy':type('SASPy',(),{'SASsession':staticmethod(fake_session)}), 'SASsession':fake_session}
exec(factory_source,ns)
assert ns[factory_name]()=='linux-stdio-fixture'
assert calls==[{'cfgname':'linuxlocal','results':'html','cfgfile':sys.argv[2]}]
def missing_sas(**kwargs):
    calls.append(kwargs)
    raise OSError('fixture: Linux SAS executable missing')
ns['saspy']=type('SASPy',(),{'SASsession':staticmethod(missing_sas)})
ns['SASsession']=missing_sas
calls.clear()
try: ns[factory_name]()
except OSError as exc: assert 'executable missing' in str(exc)
else: raise AssertionError('missing SAS was reported as successful')
assert len(calls)==1 and calls[0]['cfgname']=='linuxlocal'
print(factory_name+': explicit Linux config and no ODA fallback verified')
PY
}
close $fh;
my @args=map {SAS_ODA_Runner::_normalize_local_path_for_python($_,$python)}
  ($script,$dir,File::Spec->catfile($Bin,'..','install','sascfg_linux_local.py'));
is(system({$python} $python,@args),0,'Python session setup rejects remote/missing paths and Linux profile selects STDIO');
{
    my $html_dir = tempdir(CLEANUP => 1);
    my $expected = '<html><meta charset="utf-8"><body>'
        . ('SAS ' x 25) . chr(0x03b2) . '</body></html>';
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = 0;
    local $ENV{SAS_LOCAL_MACRO_DIR} = '';
    local $ENV{SAS_ODA_STATUS_FILE} = '';
    no warnings 'redefine';
    local *SAS_ODA_Runner::_runner_temp_dir = sub { $html_dir };
    local *SAS_ODA_Runner::_run_nonpersistent_sas_logic_via_python = sub {
        return {status => 'ok', log => 'NOTE: checked HTML', lst => $expected};
    };
    my $warning = '';
    local $SIG{__WARN__} = sub { $warning .= $_[0] };
    my $result = SAS_ODA_Runner->new(open_html => 1)->run_code('data _null_; run;');
    my $filename = $result->{htmlfilename};
    ok($filename && -s $filename, 'SAS HTML is saved');
    open my $saved, '<:raw', $filename or die "Could not read $filename: $!";
    my $bytes = do { local $/; <$saved> };
    close $saved;
    is($bytes, encode_utf8($expected), 'saved SAS HTML is UTF-8');
    unlike($warning, qr/Wide character in print/, 'Unicode HTML emits no wide-character warning');
}
done_testing();
