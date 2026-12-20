package SAS_ODA_Runner;

BEGIN {
    require File::Basename;
    require File::Spec;
    if (!$ENV{HOME}) {
        my $cwd_home = eval {
            require Cwd;
            Cwd::abs_path('.');
        } || '';
        if (defined $cwd_home && length $cwd_home) {
            $ENV{HOME} = $cwd_home;
        }
        elsif (defined $ENV{USERPROFILE} && length $ENV{USERPROFILE}) {
            $ENV{HOME} = $ENV{USERPROFILE};
        }
        elsif (defined $ENV{HOMEDRIVE} && defined $ENV{HOMEPATH} && length($ENV{HOMEDRIVE} . $ENV{HOMEPATH})) {
            $ENV{HOME} = $ENV{HOMEDRIVE} . $ENV{HOMEPATH};
        }
    }
    my $deps_dir = File::Basename::dirname(__FILE__);
    my @roots = ($deps_dir, File::Spec->catdir($deps_dir, File::Spec->updir()));
    my $python_site_for = sub {
        my ($python_bin) = @_;
        return '' unless defined $python_bin && length $python_bin;
        # A valid SASPy can live on PYTHONPATH even when a minimal interpreter
        # has no system purelib directory. Return its actual import root rather
        # than rejecting that interpreter and selecting an unrelated PATH Python.
        my $probe = 'import importlib.util, os; '
          . 'spec = importlib.util.find_spec("saspy"); '
          . 'locations = list(spec.submodule_search_locations or ()) if spec else []; '
          . 'print(os.path.dirname(locations[0]) if locations else '
          . '(os.path.dirname(spec.origin) if spec and spec.origin else ""))';
        my $pid = open my $fh, '-|', $python_bin, '-c', $probe;
        return '' unless $pid;
        my $site = <$fh>;
        my $ok = close $fh;
        return '' unless $ok && defined $site;
        $site =~ s/[\r\n]+\z//;
        $site =~ s{\\}{/}g;
        return -d $site ? $site : '';
    };
    my $append_fallback_python_bins = sub {
        my ($bins_ref) = @_;
        my $perl_bin_dir = eval { File::Basename::dirname($^X) } || '';
        if ($perl_bin_dir && -d $perl_bin_dir) {
            push @{$bins_ref}, sort glob(File::Spec->catfile($perl_bin_dir, 'python*.exe'));
            push @{$bins_ref},
              File::Spec->catfile($perl_bin_dir, 'python3'),
              File::Spec->catfile($perl_bin_dir, 'python');
        }
        if (defined $ENV{USERPROFILE} && length $ENV{USERPROFILE}) {
            push @{$bins_ref}, File::Spec->catfile($ENV{USERPROFILE}, 'anaconda3', 'python.exe');
        }
        push @{$bins_ref}, 'python3', 'python.exe', 'python';
    };
    if (!$ENV{PIPELINE_PYTHON_BIN}) {
        my @python_candidates;
        for my $root (@roots) {
            my $record = File::Spec->catfile($root, '.venv-pipeline', '.python-bin');
            if (-f $record) {
                if (open my $fh, '<', $record) {
                    my $line = <$fh>;
                    close $fh;
                    if (defined $line) {
                        $line =~ s/[\r\n]+\z//;
                        if (length($line) && -x $line) {
                            push @python_candidates, $line;
                        }
                    }
                }
            }
            for my $cand (
                File::Spec->catfile($root, 'MCP4SAS_Use_Python', '.venv', 'Scripts', 'python.exe'),
                File::Spec->catfile($root, 'MCP4SAS_Use_Python', '.venv', 'bin', 'python'),
                File::Spec->catfile($root, '.venv-pipeline', 'bin', 'python'),
                File::Spec->catfile($root, '.venv-pipeline', 'bin', 'python3'),
                File::Spec->catfile($root, '.venv-pipeline', 'Scripts', 'python.exe'),
                File::Spec->catfile($root, '.venv-pipeline', 'Scripts', 'python')
              )
            {
                push @python_candidates, $cand if -x $cand;
            }
        }
        $append_fallback_python_bins->(\@python_candidates);
        my %seen_python;
        for my $cand (@python_candidates) {
            next unless defined $cand && length $cand;
            next if $seen_python{$cand}++;
            my $site = $python_site_for->($cand);
            next unless $site;
            $ENV{PIPELINE_PYTHON_BIN} = $cand;
            $ENV{PYTHONPATH} = $site unless $ENV{PYTHONPATH};
            last;
        }
    }
    unless ($ENV{PYTHONPATH}) {
        for my $root (@roots) {
            my @site_dirs = (
                glob(File::Spec->catdir($root, '.venv-pipeline', 'lib', 'python*', 'site-packages')),
                File::Spec->catdir($root, '.venv-pipeline', 'lib', 'site-packages'),
                File::Spec->catdir($root, '.venv-pipeline', 'Lib', 'site-packages')
            );
            next unless @site_dirs;
            for my $site (@site_dirs) {
                next unless -d $site;
                $ENV{PYTHONPATH} = $site;
                last;
            }
            last if $ENV{PYTHONPATH};
        }
        if (!$ENV{PYTHONPATH}) {
            my @python_candidates;
            push @python_candidates, $ENV{PIPELINE_PYTHON_BIN}
              if $ENV{PIPELINE_PYTHON_BIN};
            $append_fallback_python_bins->(\@python_candidates);
            my %seen_python;
            for my $cand (@python_candidates) {
                next unless defined $cand && length $cand;
                next if $seen_python{$cand}++;
                my $site = $python_site_for->($cand);
                next unless $site;
                $ENV{PYTHONPATH} = $site;
                $ENV{PIPELINE_PYTHON_BIN} ||= $cand;
                last;
            }
        }
    }
}

use strict;
use warnings;
use Exporter qw(import);
use Cwd qw(getcwd abs_path);
use File::Temp qw(tempfile);
use File::Basename;
use File::Spec;
use JSON::PP qw(encode_json decode_json);
use IO::Socket::INET;
use IO::Select;
use SAS_Source_Analysis;
use SAS_Local_Home;
use SAS_Submit;
use SAS_Java_Help;

sub _runner_temp_dir {
    my $worker_temp_dir = $ENV{MCP4SAS_WORKER_TEMP_DIR} // '';
    return File::Spec->rel2abs($worker_temp_dir)
      if length($worker_temp_dir) && -d $worker_temp_dir;
    return getcwd();
}

sub normalize_local_macro_dir {
    my ($requested) = @_;
    $requested = './' unless defined($requested) && length($requested);
    if (-d $requested && opendir(my $macro_dir_handle, $requested)) {
        closedir($macro_dir_handle);
        return ($requested, '');
    }

    my $cwd = getcwd();
    die "Cannot determine the current working directory for macro discovery\n"
      unless defined($cwd) && length($cwd);
    return ($cwd, "WARNING: --macro-dir '$requested' is not reachable; using the current working directory '$cwd' instead.");
}

my $INLINE_PYTHON_SOURCE = <<'END_PYTHON';
import saspy
import json
import os
import shutil
import sys
import tempfile
import time
import threading
import traceback
import uuid
import zipfile
from datetime import datetime

sys.stdout = sys.stderr

LOAD_MACROS_CODE = '''
%macro _pipeline_bootstrap_macros;
%global _pipeline_macro_bootstrap_ok _pipeline_macro_boot_skipped _pipeline_debug_macro_exists;
%let _pipeline_macro_bootstrap_ok=0;
%let _pipeline_macro_boot_skipped=0;
%let _pipeline_debug_macro_exists=%sysmacexist(debug_macro);
%let _home=%sysfunc(pathname(HOME));
%let _macro_home=&_home/Macros;
%let _pipeline_opt_mprint=%sysfunc(getoption(mprint,keyword));
%let _pipeline_opt_mlogic=%sysfunc(getoption(mlogic,keyword));
%let _pipeline_opt_symbolgen=%sysfunc(getoption(symbolgen,keyword));
%let _pipeline_opt_notes=%sysfunc(getoption(notes,keyword));
%let _pipeline_opt_source=%sysfunc(getoption(source,keyword));
%let _pipeline_opt_source2=%sysfunc(getoption(source2,keyword));
options nomprint nomlogic nosymbolgen nonotes nosource nosource2;
%if %sysfunc(fileexist("&_home/importallmacros_ue.sas")) %then %do;
    %include "&_home/importallmacros_ue.sas";
%end;
%else %if %sysfunc(fileexist("&_macro_home/importallmacros_ue.sas")) %then %do;
    %include "&_macro_home/importallmacros_ue.sas";
%end;
%else %do;
    filename M url "https://raw.githubusercontent.com/chengzhongshan/COVID19_GWAS_Analyzer/main/Macros/importallmacros_ue.sas";
    %include M;
    filename M clear;
%end;
%if %sysmacexist(importallmacros_ue) %then %do;
    %importallmacros_ue(MacroDir=&_macro_home,fileRgx=.,verbose=0);
    %let _pipeline_macro_bootstrap_ok=1;
%end;
options &_pipeline_opt_mprint &_pipeline_opt_mlogic &_pipeline_opt_symbolgen &_pipeline_opt_notes &_pipeline_opt_source &_pipeline_opt_source2;
%put NOTE: PIPELINE_DEBUG_MACRO_EXISTS=&_pipeline_debug_macro_exists (diagnostic only, SAS ODA may preload DEBUG_MACRO);
%put NOTE: PIPELINE_MACRO_BOOTSTRAP_SKIPPED=&_pipeline_macro_boot_skipped;
%put NOTE: PIPELINE_MACRO_BOOTSTRAP_OK=&_pipeline_macro_bootstrap_ok;
%mend;
%_pipeline_bootstrap_macros;
'''

SUBMIT_HEARTBEAT_SECONDS = max(0, int(os.environ.get('SAS_ODA_SUBMIT_HEARTBEAT_SECONDS', '20') or '20'))
STATUS_FILE = os.environ.get('SAS_ODA_STATUS_FILE') or ''

def _status_timestamp():
    return time.strftime('%Y-%m-%d %H:%M:%S', time.localtime())

def _artifact_path_for_suffix(suffix):
    if STATUS_FILE and STATUS_FILE.endswith('.run.status.json'):
        return STATUS_FILE[:-len('.run.status.json')] + suffix
    base_dir = os.path.dirname(STATUS_FILE) if STATUS_FILE else os.getcwd()
    return os.path.join(base_dir or os.getcwd(), suffix.lstrip('.'))

def _coerce_epoch(value):
    if value is None:
        return None
    if isinstance(value, (int, float)):
        return int(value)
    text = str(value).strip()
    if not text:
        return None
    text = ' '.join(text.split())
    for fmt in (
        '%d%b%Y:%H:%M:%S',
        '%d%b%Y:%H:%M',
        '%d%b%Y %H:%M:%S',
        '%d%b%Y %H:%M',
        '%Y-%m-%d %H:%M:%S',
        '%Y-%m-%d %H:%M',
        '%m/%d/%Y %H:%M:%S',
        '%m/%d/%Y %H:%M',
        '%a, %d %b %Y %H:%M:%S',
    ):
        try:
            return int(datetime.strptime(text, fmt).timestamp())
        except Exception:
            pass
    try:
        return int(datetime.fromisoformat(text).timestamp())
    except Exception:
        return None

def _local_file_metadata(local_path):
    stat = os.stat(local_path)
    created_epoch = None
    modified_epoch = None
    try:
        created_epoch = int(os.path.getctime(local_path))
    except Exception:
        pass
    try:
        modified_epoch = int(os.path.getmtime(local_path))
    except Exception:
        pass
    return {
        'size': int(stat.st_size),
        'created_epoch': created_epoch,
        'modified_epoch': modified_epoch,
    }

def _remote_file_matches_local_upload(remote_info, local_path):
    if not isinstance(remote_info, dict) or not remote_info.get('exists'):
        return False
    try:
        local_meta = _local_file_metadata(local_path)
    except Exception:
        return False
    remote_size = remote_info.get('size')
    if remote_size is None:
        return False
    try:
        if int(remote_size) != int(local_meta.get('size') or 0):
            return False
    except Exception:
        return False
    remote_epochs = []
    local_epochs = []
    for key in ('created_epoch', 'modified_epoch'):
        value = remote_info.get(key)
        if value is not None:
            try:
                remote_epochs.append(int(value))
            except Exception:
                pass
        local_value = local_meta.get(key)
        if local_value is not None:
            try:
                local_epochs.append(int(local_value))
            except Exception:
                pass
    if not remote_epochs or not local_epochs:
        return False
    for remote_epoch in remote_epochs:
        for local_epoch in local_epochs:
            if abs(remote_epoch - local_epoch) <= 2:
                return True
    return False

def _remote_upload_size_ok(remote_info, expected_size):
    if not isinstance(remote_info, dict) or not remote_info.get('exists'):
        return False
    remote_size = remote_info.get('size')
    if remote_size is None:
        return False
    try:
        return int(remote_size) == int(expected_size or 0)
    except Exception:
        return False

def _stage_upload_source(local_path, remote_name):
    suffix = os.path.splitext(remote_name or '')[1] or '.tmp'
    fd, staged_path = tempfile.mkstemp(prefix='sas_upload_stage_', suffix=suffix)
    os.close(fd)
    shutil.copy2(local_path, staged_path)
    return staged_path

def _write_text_artifact(path, text):
    if not path:
        return
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
    except Exception:
        pass
    with open(path, 'w', encoding='utf-8') as fh:
        fh.write(text or '')

def _write_status(update):
    if not STATUS_FILE:
        return
    payload = {}
    try:
        if os.path.exists(STATUS_FILE):
            with open(STATUS_FILE, 'r', encoding='utf-8') as fh:
                raw = fh.read().strip()
                if raw:
                    payload = json.loads(raw)
    except Exception:
        payload = {}
    payload.update(update or {})
    payload['last_update'] = _status_timestamp()
    payload['last_update_epoch'] = int(time.time())
    tmp_path = STATUS_FILE + '.tmp'
    try:
        os.makedirs(os.path.dirname(STATUS_FILE), exist_ok=True)
    except Exception:
        pass
    with open(tmp_path, 'w', encoding='utf-8') as fh:
        json.dump(payload, fh, ensure_ascii=False, sort_keys=True)
    os.replace(tmp_path, STATUS_FILE)

def _iter_saspy_cfg_names():
    preferred = os.environ.get('SASPY_CFGNAME') or os.environ.get('SASPY_CONFIG_NAME')
    if preferred:
        yield preferred
        return
    for name in ('oda', 'default'):
        yield name

def _open_sas_session():
    last_exc = None
    for cfgname in _iter_saspy_cfg_names():
        try:
            return saspy.SASsession(cfgname=cfgname, results='html', cfgfile=os.environ.get('SASPY_CFGFILE') or None)
        except Exception as exc:
            last_exc = exc
    if last_exc is not None:
        if os.environ.get('SASPY_CFGNAME') or os.environ.get('SASPY_CONFIG_NAME'):
            raise last_exc
        try:
            return saspy.SASsession(results='html', cfgfile=os.environ.get('SASPY_CFGFILE') or None)
        except Exception:
            raise last_exc
    return saspy.SASsession(results='html', cfgfile=os.environ.get('SASPY_CFGFILE') or None)

def _format_elapsed(seconds):
    seconds = max(0, int(seconds or 0))
    hrs, rem = divmod(seconds, 3600)
    mins, secs = divmod(rem, 60)
    if hrs:
        return f"{hrs}h {mins}m {secs}s"
    if mins:
        return f"{mins}m {secs}s"
    return f"{secs}s"

def _print_submit_heartbeat(label, elapsed_seconds):
    stream = sys.stderr
    stream.write(f"{label} is still running in SAS ODA... elapsed {_format_elapsed(elapsed_seconds)}\n")
    stream.flush()
    _write_status({
        'state': 'running',
        'phase': 'submit_heartbeat',
        'message': f"{label} is still running in SAS ODA... elapsed {_format_elapsed(elapsed_seconds)}",
        'elapsed_seconds': int(elapsed_seconds or 0),
    })

def _submit_with_heartbeat(sess, sas_code, label="SAS ODA job"):
    # SASPy COM objects belong to the thread that created the workspace.
    # Keep COM submits there; the outer CLI process timeout still applies.
    uses_com = type(getattr(sess, '_io', None)).__module__.endswith('.sasiocom')
    if SUBMIT_HEARTBEAT_SECONDS <= 0 or uses_com:
        return submit_user_code(sess, sas_code)

    holder = {}
    done = threading.Event()

    def _worker():
        try:
            holder['res'] = submit_user_code(sess, sas_code)
        except BaseException as exc:
            holder['err'] = exc
            holder['tb'] = traceback.format_exc()
        finally:
            done.set()

    worker = threading.Thread(target=_worker, daemon=True)
    worker.start()

    start = time.time()
    last_heartbeat = start
    while not done.wait(2.0):
        now = time.time()
        if now - last_heartbeat >= SUBMIT_HEARTBEAT_SECONDS:
            _print_submit_heartbeat(label, now - start)
            last_heartbeat = now

    worker.join()
    if 'err' in holder:
        detail = holder.get('tb') or repr(holder['err'])
        raise RuntimeError(detail)
    return holder.get('res', {})

def _env_truthy(value):
    return str(value or '').strip().lower() in ('1', 'true', 'yes', 'y', 'on')

_LAST_SASPY_SUBPROCESS_ID = 'unknown'

def get_session(session_obj):
    global _LAST_SASPY_SUBPROCESS_ID
    if session_obj is None or not hasattr(session_obj, '_session'):
        session_obj = type('SessionWrapper', (), {})()
        session_obj._session = open_session_with_diagnostics(_open_sas_session)
        configure_local_templates(session_obj._session)
        configure_local_home(session_obj._session, os.environ.get('SAS_LOCAL_HOME_DIR', ''))
        session_obj._macros_loaded = False
        _LAST_SASPY_SUBPROCESS_ID = _saspy_subprocess_id(session_obj)

    return session_obj._session, session_obj

def _saspy_subprocess_id(session_obj):
    sess = getattr(session_obj, '_session', None)
    io_obj = getattr(sess, '_io', None)
    pid_obj = getattr(io_obj, 'pid', None)
    if hasattr(pid_obj, 'pid'):
        pid_obj = pid_obj.pid
    return str(pid_obj) if pid_obj not in (None, '') else 'unknown'

def ensure_macros_loaded(session_obj):
    session, session_obj = get_session(session_obj)
    if getattr(session_obj, '_macros_loaded', False):
        return session, session_obj

    bootstrap_started_at = _status_timestamp()
    bootstrap_started_epoch = time.time()
    bootstrap_log_path = _artifact_path_for_suffix('.macro_bootstrap.log.txt')
    _write_text_artifact(
        bootstrap_log_path,
        "\n".join([
            f"Bootstrap Start: {bootstrap_started_at}",
            "Bootstrap End: ",
            "Elapsed Seconds: ",
            "Bootstrap OK: ",
            "Debug Macro Preexisted (diagnostic only): ",
            "Bootstrap Skipped: ",
            "Warning: ",
            "Status: running",
            "",
            "=== SAS Macro Bootstrap Log ===",
            "",
        ])
    )
    _write_status({
        'state': 'running',
        'phase': 'macro_bootstrap_start',
        'message': f'SAS ODA macro bootstrap started at {bootstrap_started_at}',
        'bootstrap_started_at': bootstrap_started_at,
        'bootstrap_log_path': bootstrap_log_path,
    })
    sys.stderr.write(f"SAS ODA macro bootstrap started at {bootstrap_started_at}\n")
    sys.stderr.flush()
    res = _submit_with_heartbeat(session, LOAD_MACROS_CODE, "SAS ODA macro bootstrap")
    log = res.get('LOG', '')
    bootstrap_ok = ''
    debug_macro_exists = ''
    bootstrap_skipped = ''
    try:
        bootstrap_ok = str(session.symget('_pipeline_macro_bootstrap_ok') or '').strip()
        debug_macro_exists = str(session.symget('_pipeline_debug_macro_exists') or '').strip()
        bootstrap_skipped = str(session.symget('_pipeline_macro_boot_skipped') or '').strip()
    except Exception:
        bootstrap_ok = ''
        debug_macro_exists = ''
        bootstrap_skipped = ''
    if not bootstrap_ok and 'PIPELINE_MACRO_BOOTSTRAP_OK=1' in log:
        bootstrap_ok = '1'
    if not debug_macro_exists and 'PIPELINE_DEBUG_MACRO_EXISTS=1' in log:
        debug_macro_exists = '1'
    if not bootstrap_skipped and 'PIPELINE_MACRO_BOOTSTRAP_SKIPPED=1' in log:
        bootstrap_skipped = '1'
    warning = bootstrap_ok != '1'
    bootstrap_finished_at = _status_timestamp()
    bootstrap_elapsed_seconds = round(time.time() - bootstrap_started_epoch, 2)
    _write_text_artifact(
        bootstrap_log_path,
        "\n".join([
            f"Bootstrap Start: {bootstrap_started_at}",
            f"Bootstrap End: {bootstrap_finished_at}",
            f"Elapsed Seconds: {bootstrap_elapsed_seconds}",
            f"Bootstrap OK: {bootstrap_ok or '0'}",
            f"Debug Macro Preexisted (diagnostic only): {debug_macro_exists or '0'}",
            f"Bootstrap Skipped: {bootstrap_skipped or '0'}",
            f"Warning: {1 if warning else 0}",
            "",
            "=== SAS Macro Bootstrap Log ===",
            log or '',
        ]) + "\n"
    )
    _write_status({
        'state': 'running',
        'phase': 'macro_bootstrap_done',
        'message': f'SAS ODA macro bootstrap finished in {bootstrap_elapsed_seconds}s',
        'bootstrap_started_at': bootstrap_started_at,
        'bootstrap_finished_at': bootstrap_finished_at,
        'bootstrap_elapsed_seconds': bootstrap_elapsed_seconds,
        'bootstrap_ok': bootstrap_ok or '0',
        'debug_macro_exists': debug_macro_exists or '0',
        'bootstrap_skipped': bootstrap_skipped or '0',
        'bootstrap_warning': bool(warning),
        'bootstrap_log_path': bootstrap_log_path,
    })
    sys.stderr.write(
        f"SAS ODA macro bootstrap finished at {bootstrap_finished_at} "
        f"(elapsed {bootstrap_elapsed_seconds}s, ok={bootstrap_ok or '0'}, "
        f"debug_macro_exists={debug_macro_exists or '0'}, skipped={bootstrap_skipped or '0'})\n"
    )
    sys.stderr.write(f"Bootstrap-only SAS log saved to: {bootstrap_log_path}\n")
    sys.stderr.flush()

    import sys as _sys
    if warning:
        _sys.__stderr__.write("WARNING: Macro load may have failed - check log above\n")

    session_obj._macro_bootstrap_log = log
    session_obj._macro_bootstrap_ok = bootstrap_ok
    session_obj._debug_macro_exists = debug_macro_exists
    session_obj._macro_bootstrap_skipped = bootstrap_skipped
    session_obj._macro_bootstrap_warning = warning
    session_obj._macro_bootstrap_started_at = bootstrap_started_at
    session_obj._macro_bootstrap_finished_at = bootstrap_finished_at
    session_obj._macro_bootstrap_elapsed_seconds = bootstrap_elapsed_seconds
    session_obj._macro_bootstrap_log_path = bootstrap_log_path
    session_obj._macros_loaded = bootstrap_ok == '1'
    return session, session_obj

def _session_home_value(sess):
    if getattr(sess, '_pipeline_local_home', ''):
        return sess._pipeline_local_home
    if getattr(sess, '_pipeline_detected_home', ''):
        return sess._pipeline_detected_home
    cfg = getattr(getattr(sess, '_io', None), 'sascfg', None)
    hosts = getattr(cfg, 'iomhost', ()) or ()
    hosts = [hosts] if isinstance(hosts, str) else hosts
    is_oda = any(str(host).lower().rstrip('.').endswith('.oda.sas.com') for host in hosts)
    if not is_oda:
        # A local Windows/STDIO session must not inherit an ODA account's
        # /home/user destination from the client's auth file or SYSUSERID.
        sess.submit(r"""
%global _mg_homepath;
%let _mg_homepath=;
data _null_;
  length _mg_path $4096;
  array _mg_candidates[6] $4096 _temporary_;
  if symexist('_USERHOME') then _mg_candidates[1]=symget('_USERHOME');
  if fileref('HOME')=0 then _mg_candidates[2]=pathname('HOME');
  if upcase(symget('SYSSCP'))='WIN' then do;
    _mg_candidates[3]=sysget('USERPROFILE');
    _mg_candidates[4]=cats(sysget('HOMEDRIVE'),sysget('HOMEPATH'));
  end;
  else _mg_candidates[3]=sysget('HOME');
  _mg_candidates[6]=pathname('WORK');
  do _mg_i=1 to dim(_mg_candidates);
    _mg_path=_mg_candidates[_mg_i];
    if not missing(_mg_path) then do;
      _mg_rc=filename('mghome',strip(_mg_path));
      _mg_did=dopen('mghome');
      if _mg_did>0 then do;
        _mg_rc=dclose(_mg_did);
        call symputx('_mg_homepath',strip(_mg_path),'G');
        _mg_rc=filename('HOME',strip(_mg_path));
        leave;
      end;
    end;
  end;
  _mg_rc=filename('mghome');
run;
""", results='text')
        detected = str(sess.symget('_mg_homepath') or '').strip()
        if not detected:
            raise RuntimeError('SAS did not provide an accessible HOME directory; configure dir4local_sas_home explicitly.')
        sess._pipeline_detected_home = detected
        return detected
    userid = str(getattr(cfg, 'omruser', '') or '').strip()
    authkey = str(getattr(cfg, 'authkey', '') or '').strip()
    if not userid:
        authfile = os.path.join(os.path.expanduser('~'), '_authinfo' if os.name == 'nt' else '.authinfo')
        try:
            with open(authfile, 'r', encoding='utf-8') as handle:
                for line in handle:
                    fields = line.split()
                    if len(fields) == 5 and (not authkey or fields[0] == authkey) and fields[1] == 'user' and fields[3] == 'password':
                        userid = fields[2]
                        break
        except OSError:
            pass
    home_user = userid.split('@', 1)[0]
    if home_user and home_user.lower() not in ('admin', 'root') and all(c.isalnum() or c in '._-' for c in home_user):
        return f"/home/{home_user}"
    sess.submit(r'''
%global _mg_homepath;
%let _mg_homepath=;
%if %symexist(_USERHOME) %then %let _mg_homepath=%superq(_USERHOME);
%if %superq(_mg_homepath)= %then %let _mg_homepath=%sysget(HOME);
%if %superq(_mg_homepath)= %then %let _mg_homepath=%sysfunc(pathname(HOME));
''', results='text')
    userid = str(sess.symget('SYSUSERID') or '').strip()
    home_user = userid.split('@', 1)[0]
    if home_user and home_user.lower() not in ('admin', 'root') and all(c.isalnum() or c in '._-' for c in home_user):
        return f"/home/{home_user}"
    return str(sess.symget('_mg_homepath') or '').strip()

def run_fileinfo(sess, remote_path):
    import re
    if remote_path.startswith('~/'):
        home = _session_home_value(sess)
        remote_path = f"{home}/{remote_path[2:]}"
    safe_path = remote_path.replace('"', '""')
    sas_code = f"""
    filename myfile "{safe_path}";
    data _null_;
        length _size $64 _created $128 _modified $128;
        length _exists_flag 8;
        _exists_flag = fexist('myfile');
        if _exists_flag then do;
            call symputx('_remote_exists','1','G');
            fid = fopen('myfile','I',1,'B');
            if fid > 0 then do;
                _size = compress(finfo(fid,'File Size (bytes)'));
                if missing(_size) then _size = compress(finfo(fid,'File Size'));
                _created = strip(finfo(fid,'Create Time'));
                if missing(_created) then _created = strip(finfo(fid,'Created'));
                _modified = strip(finfo(fid,'Last Modified'));
                if missing(_modified) then _modified = strip(finfo(fid,'Last Modified Time'));
                if missing(_modified) then _modified = strip(finfo(fid,'Modification Time'));
                rc = fclose(fid);
            end;
            call symputx('_remote_size', _size, 'G');
            call symputx('_remote_created', _created, 'G');
            call symputx('_remote_modified', _modified, 'G');
        end;
        else do;
            call symputx('_remote_exists','0','G');
            call symputx('_remote_size', '', 'G');
            call symputx('_remote_created', '', 'G');
            call symputx('_remote_modified', '', 'G');
        end;
    run;
    """
    # Return all metadata in the same text response: symget would submit
    # four additional SAS programs, particularly costly over IOM/ODA.
    for key in ('exists', 'size', 'created', 'modified'):
        sas_code += f'\n%put MCP4SAS_META_{key.upper()}=%superq(_remote_{key});'
    result = sess.submit(sas_code, results='text')
    log = str((result or {}).get('LOG', '') or '')
    if re.search(r'^\s*ERROR(?:\s+\d+[-:]|:)', log, re.M):
        raise RuntimeError('SAS file metadata query failed:\n' + log)
    metadata = dict(re.findall(r'^MCP4SAS_META_(EXISTS|SIZE|CREATED|MODIFIED)=([^\r\n]*)', log, re.M))
    if set(metadata) != {'EXISTS', 'SIZE', 'CREATED', 'MODIFIED'}:
        raise RuntimeError('Incomplete SAS file metadata response')
    exists, size, created, modified = (metadata[k].strip() for k in ('EXISTS', 'SIZE', 'CREATED', 'MODIFIED'))
    exists_text = str(exists).strip() if exists is not None else ''
    size_text = str(size).strip() if size is not None else ''
    size_val = int(size_text) if size_text.isdigit() else None
    created = str(created).strip() if created is not None and str(created).strip() else None
    modified = str(modified).strip() if modified is not None and str(modified).strip() else None
    exists_flag = (
        exists_text not in ('', '0', '0.0', 'false', 'False', 'FALSE')
        or size_val is not None
        or created is not None
        or modified is not None
    )
    return {
        'exists': exists_flag,
        'size': size_val,
        'path': remote_path,
        'created': created,
        'modified': modified,
        'created_epoch': _coerce_epoch(created),
        'modified_epoch': _coerce_epoch(modified),
    }

def _print_upload_progress(label, transferred, total, done=False):
    total = max(int(total or 0), 1)
    transferred = max(0, min(int(transferred or 0), total))
    pct = int((transferred * 100) / total)
    bar_width = 24
    filled = min(bar_width, int((pct * bar_width) / 100))
    bar = '#' * filled + '-' * (bar_width - filled)
    msg = f"{label} [{bar}] {pct:3d}% ({transferred:,}/{total:,} bytes)"
    stream = sys.stdout
    if done:
        stream.write(msg + "\n")
    else:
        stream.write(msg + "\r")
    stream.flush()
    _write_status({
        'state': 'uploading',
        'phase': 'upload_progress',
        'message': msg,
        'bytes_transferred': int(transferred or 0),
        'bytes_total': int(total or 0),
        'progress_done': bool(done),
    })

def _poll_local_file_progress(local_path, total_size, stop_event, label):
    # The caller reports 0% at startup and 100% after checking the size.
    last_pct = 0
    try:
        while not stop_event.is_set():
            try:
                size = os.path.getsize(local_path) if os.path.exists(local_path) else 0
                pct = int((size * 100) / max(int(total_size or 1), 1))
                if last_pct < pct < 100 and not stop_event.is_set():
                    _print_upload_progress(label, size, total_size, done=False)
                    last_pct = pct
            except Exception:
                pass
            stop_event.wait(1.5)
    finally:
        pass

def _poll_remote_upload_progress(remote_path, local_size, stop_event, label):
    poll_sess = None
    # The caller reports 0% at startup and 100% after checking the size.
    last_pct = 0
    try:
        while not stop_event.is_set():
            try:
                if poll_sess is None:
                    poll_sess = _open_sas_session()
                info = run_fileinfo(poll_sess, remote_path)
                size = info.get('size') or 0
                pct = int((size * 100) / max(int(local_size or 1), 1))
                if last_pct < pct < 100 and not stop_event.is_set():
                    _print_upload_progress(label, size, local_size, done=False)
                    last_pct = pct
            except Exception:
                pass
            stop_event.wait(3.0)
    finally:
        try:
            if poll_sess is not None:
                poll_sess.endsas()
        except Exception:
            pass

def _submit_result_has_visible_content(res):
    if not isinstance(res, dict):
        return False
    log = str(res.get('LOG', '') or '')
    lst = str(res.get('LST', '') or '')
    return bool(log.strip() or lst.strip())

def _probe_session_after_empty_submit(session):
    try:
        probe = session.submit("%put PIPELINE_POST_SUBMIT_PING;")
        probe_log = str((probe or {}).get('LOG', '') or '')
        if 'PIPELINE_POST_SUBMIT_PING' in probe_log:
            return True, ''
        probe_lst = str((probe or {}).get('LST', '') or '')
        if probe_log.strip() or probe_lst.strip():
            return True, probe_log or probe_lst
        return False, 'Probe submit after empty result also returned no visible log/listing content.'
    except BaseException as exc:
        detail = traceback.format_exc()
        return False, f"{type(exc).__name__}: {exc}\n{detail}"

def run_sas_logic(sas_code, session_obj):
    try:
        macro_log = ''
        macro_warning = False
        _write_status({
            'state': 'running',
            'phase': 'submit_start',
            'message': 'Preparing SAS submit',
        })
        if _env_truthy(os.environ.get('SAS_ODA_AUTOLOAD_MACROS', '1')):
            _write_status({
                'state': 'running',
                'phase': 'macro_bootstrap',
                'message': 'Loading SAS macros from ~/Macros',
            })
            session, session_obj = ensure_macros_loaded(session_obj)
            macro_log = getattr(session_obj, '_macro_bootstrap_log', '') or ''
            macro_warning = bool(getattr(session_obj, '_macro_bootstrap_warning', False))
        else:
            session, session_obj = get_session(session_obj)
        _write_status({
            'state': 'running',
            'phase': 'submit_active',
            'message': 'Submitting SAS program to SAS ODA',
        })
        res = _submit_with_heartbeat(session, sas_code, "SAS ODA job")
        if not _submit_result_has_visible_content(res):
            alive, probe_detail = _probe_session_after_empty_submit(session)
            if not alive:
                return ["ERROR", "SAS submit returned empty output and the SAS session was no longer usable afterwards.\n" + probe_detail, session_obj]
        log = str(res.get('LOG', ''))
        lst = str(res.get('LST', ''))
        if macro_log and macro_warning:
            log = "=== SAS ODA Macro Bootstrap Log ===\n" + str(macro_log) + "\n=== End SAS ODA Macro Bootstrap Log ===\n\n" + log
        _write_status({
            'state': 'running',
            'phase': 'submit_returned',
            'message': 'SAS submit returned to the wrapper',
            'log_length': len(log),
            'listing_length': len(lst),
        })
        return [log, lst, session_obj]
    except BaseException as e:
        detail = traceback.format_exc()
        _write_status({
            'state': 'failed',
            'phase': 'submit_exception',
            'message': f"{type(e).__name__}: {e}",
            'complete': True,
            'success': False,
        })
        return ["ERROR", f"{type(e).__name__}: {e}\n{detail}", session_obj]

def delete_file(remote_file,remote_dir,session_obj):
    remote_file, remote_dir = normalize_delete_target(remote_file, remote_dir, session_obj)
    remote_path = join_remote_path(remote_dir, remote_file)
    safe_path = remote_path.replace('"', '""')
    sas_code = f"""
    filename myfile "{safe_path}";
    data _null_;
        rc = fdelete("myfile");
    run;
    """
    try:
        session, session_obj = get_session(session_obj)
        res=session.submit(sas_code)
        log = str(res.get('LOG', ''))
        lst = str(res.get('LST', ''))
        return f"File deletion attempted for {remote_path}.", session_obj
    except Exception as e:
        return f"PYTHON ERROR : {str(e)}", session_obj

def delete_files_bulk(items, session_obj):
    """Delete and verify a manifest in one SASPy session and one SAS submit."""
    session, session_obj = get_session(session_obj)
    normalized = []
    for index, item in enumerate(list(items or []), start=1):
        remote_file = str(item.get('remote_file', '') or '')
        remote_dir = str(item.get('remote_dir', '') or '')
        remote_file, remote_dir = normalize_delete_target(remote_file, remote_dir, session_obj)
        remote_path = join_remote_path(remote_dir, remote_file)
        fileref = f"d{index:07d}"
        normalized.append((fileref, remote_path))

    if not normalized:
        return [], session_obj

    lines = []
    for fileref, remote_path in normalized:
        safe_path = remote_path.replace('"', '""')
        lines.append(f'filename {fileref} "{safe_path}";')
    lines.append('data _null_;')
    for index, (fileref, _remote_path) in enumerate(normalized, start=1):
        lines.append(f'  rc=fdelete("{fileref}");')
        lines.append(f'  call symputx("_bulk_del_exists_{index}", fexist("{fileref}"), "G");')
        lines.append(f'  call symputx("_bulk_del_rc_{index}", rc, "G");')
    lines.append('run;')
    for fileref, _remote_path in normalized:
        lines.append(f'filename {fileref} clear;')

    res = session.submit("\n".join(lines))
    log = str((res or {}).get('LOG', ''))
    results = []
    still_present = []
    for index, (_fileref, remote_path) in enumerate(normalized, start=1):
        exists_text = str(session.symget(f'_bulk_del_exists_{index}') or '').strip()
        rc_text = str(session.symget(f'_bulk_del_rc_{index}') or '').strip()
        exists = exists_text not in ('', '0', '0.0', 'false', 'False', 'FALSE')
        results.append({'remote_path': remote_path, 'exists': exists, 'delete_rc': rc_text})
        if exists:
            still_present.append(remote_path)
    if still_present:
        raise IOError(
            'Remote file(s) still exist after bulk delete: ' + ', '.join(still_present)
            + ('\n' + log if log else '')
        )
    return results, session_obj

def resolve_remote_path(remote_filepath, session_obj):
    if remote_filepath == '~':
        return get_sas_home(session_obj)[0]
    if remote_filepath.startswith('~/'):
        home = get_sas_home(session_obj)[0]
        remote_filepath = f"{home}/{remote_filepath[2:]}"
    return remote_filepath

def join_remote_path(remote_dir, remote_file):
    remote_dir = str(remote_dir or '')
    remote_file = str(remote_file or '')
    if remote_dir in ('', '.'):
        return remote_file
    if remote_dir == '/':
        return f"/{remote_file.lstrip('/')}"
    return f"{remote_dir.rstrip('/')}/{remote_file.lstrip('/')}"

def normalize_delete_target(remote_file, remote_dir, session_obj):
    remote_file = str(remote_file or '')
    remote_dir = str(remote_dir or '')
    if remote_file.startswith('~/') or remote_file.startswith('/'):
        remote_path = resolve_remote_path(remote_file, session_obj)
        remote_dir = os.path.dirname(remote_path) or '/'
        remote_file = os.path.basename(remote_path)
        return remote_file, remote_dir
    if not remote_dir or remote_dir.strip() in ('', '.'):
        remote_dir = get_sas_home(session_obj)[0]
    elif remote_dir.strip() == '~':
        remote_dir = get_sas_home(session_obj)[0]
    elif remote_dir.startswith('~/'):
        remote_dir = resolve_remote_path(remote_dir, session_obj)
    return remote_file, remote_dir

def download_file(remote_filepath, local_path, session_obj):
    try:
        session, session_obj = get_session(session_obj)
        requested_remote_path = str(remote_filepath or '')
        filename = os.path.basename(requested_remote_path)

        # Logic to handle empty local_path
        if not local_path or local_path.strip() == '':
            local_path = filename # Removed the leading '.' unless you specifically wanted a hidden file
        local_path = os.path.abspath(local_path)

        dir_name = os.path.dirname(local_path)

        if dir_name and not os.path.exists(dir_name):
            os.makedirs(dir_name, exist_ok=True)
        remote_info, session_obj = remote_file_info(requested_remote_path, session_obj)
        if not isinstance(remote_info, dict) or not remote_info.get('exists'):
            raise FileNotFoundError(f"Remote file does not exist in SAS ODA: {requested_remote_path}")
        resolved_remote_path = remote_info.get('path') or requested_remote_path
        remote_size = 0
        if isinstance(remote_info, dict):
            remote_size = remote_info.get('size') or 0
        stop_event = threading.Event()
        poller = None
        try:
            if remote_size >= 10 * 1024 * 1024:
                _print_upload_progress("Download progress", 0, remote_size, done=False)
                poller = threading.Thread(
                    target=_poll_local_file_progress,
                    args=(local_path, remote_size, stop_event, "Download progress"),
                    daemon=True,
                )
                poller.start()
            session.download(local_path, resolved_remote_path)
        finally:
            stop_event.set()
            if poller is not None:
                poller.join(timeout=5)
        if not os.path.exists(local_path):
            raise FileNotFoundError(f"Download returned without creating local file: {local_path}")
        final_size = os.path.getsize(local_path)
        if remote_size > 0 and final_size <= 0:
            raise IOError(f"Downloaded local file is empty despite non-empty remote file: {local_path}")
        if remote_size >= 10 * 1024 * 1024:
            _print_upload_progress("Download progress", final_size, remote_size, done=True)
        return local_path, session_obj
    except Exception as e:
        # It's good practice to catch or log the error here
        print(f"Download failed: {e}")
        return None, session_obj

def remote_file_info(remote_filepath, session_obj):
    try:
        session, session_obj = get_session(session_obj)
        remote_filepath = resolve_remote_path(remote_filepath, session_obj)
        safe_path = remote_filepath.replace('"', '""')
        sas_code = f'''
        filename myfile "{safe_path}";
        data _null_;
            length _size $64 _exists $8;
            length _exists_flag 8;
            _exists_flag = fexist('myfile');
            if _exists_flag then do;
                call symputx('_remote_exists','1','G');
                fid = fopen('myfile','I',1,'B');
                if fid > 0 then do;
                    _size = compress(finfo(fid,'File Size (bytes)'));
                    if missing(_size) then _size = compress(finfo(fid,'File Size'));
                    rc = fclose(fid);
                end;
                call symputx('_remote_size', _size, 'G');
            end;
            else do;
                call symputx('_remote_exists','0','G');
                call symputx('_remote_size', '', 'G');
            end;
        run;
        '''
        session.submit(sas_code)
        exists = session.symget('_remote_exists')
        size = session.symget('_remote_size')
        exists_text = str(exists).strip() if exists is not None else ''
        size_text = str(size).strip() if size is not None else ''
        size_num = int(size_text) if size_text.isdigit() else None
        exists_flag = exists_text not in ('', '0', '0.0', 'false', 'False', 'FALSE') or (size_num is not None)
        return {'exists': exists_flag, 'size': size_num, 'path': remote_filepath}, session_obj
    except Exception as e:
        return f"PYTHON ERROR: {str(e)}", session_obj

def upload_file(local_path, session_obj, progress_label=None, skip_if_same=True):
    try:
        session, session_obj = get_session(session_obj)
        sashomepath = get_sas_home(session_obj)[0]
        remote_name = os.path.basename(local_path.replace('\\', '/'))
        remote_path = f"{sashomepath}/{remote_name}"
        local_size = os.path.getsize(local_path)
        display_label = progress_label or f"dependency upload: {remote_name}"
        progress_line_label = f"Upload progress [{display_label}]"
        if skip_if_same:
            try:
                existing_info = run_fileinfo(session, remote_path)
            except Exception:
                existing_info = None
            if _remote_file_matches_local_upload(existing_info, local_path):
                print(
                    f"Upload step: {display_label} -> {remote_path} already matches local size/timestamp; skipping upload.",
                    flush=True,
                )
                return remote_path, session_obj
        print(f"Upload step: {display_label} -> {remote_path} ({local_size:,} bytes)", flush=True)
        def _upload_once(source_path):
            stop_event = threading.Event()
            poller = None
            try:
                if local_size >= 10 * 1024 * 1024:
                    _print_upload_progress(progress_line_label, 0, local_size, done=False)
                    poller = threading.Thread(
                        target=_poll_remote_upload_progress,
                        args=(remote_path, local_size, stop_event, progress_line_label),
                        daemon=True,
                    )
                    poller.start()
                session.upload(source_path, remote_path)
            finally:
                stop_event.set()
                if poller is not None:
                    poller.join(timeout=5)
        _upload_once(local_path)
        try:
            info = run_fileinfo(session, remote_path)
        except Exception:
            info = None
        if not _remote_upload_size_ok(info, local_size):
            staged_path = None
            try:
                staged_path = _stage_upload_source(local_path, remote_name)
                print(
                    f"Upload verification retry [{display_label}]: remote size mismatch after initial upload; retrying from staged temp copy.",
                    flush=True,
                )
                _upload_once(staged_path)
                info = run_fileinfo(session, remote_path)
            finally:
                if staged_path and os.path.exists(staged_path):
                    try:
                        os.unlink(staged_path)
                    except Exception:
                        pass
        if not _remote_upload_size_ok(info, local_size):
            got_size = info.get('size') if isinstance(info, dict) else None
            raise IOError(f"Uploaded remote file size mismatch for {remote_path}: expected {local_size} bytes, got {got_size}")
        final_size = info.get('size') if isinstance(info, dict) else local_size
        _print_upload_progress(progress_line_label, final_size, local_size, done=True)
        return remote_path, session_obj
    except Exception as e:
        return f"PYTHON ERROR: {str(e)}", session_obj

def _sas_archive_quote(value):
    return str(value or '').replace('"', '""')

def _archive_transfer_enabled(payload):
    value = payload.get('archive_transfers', True)
    if isinstance(value, str):
        return value.strip().lower() not in ('0', 'false', 'no', 'off')
    return bool(value)

def _archive_member_name(index, token):
    return f"mgw_{token}_{index + 1:06d}.bin"

def _submit_archive_code(session, sas_code, operation):
    res = session.submit(sas_code)
    log = str((res or {}).get('LOG', ''))
    try:
        failed = str(session.symget('_mg_archive_error') or '').strip()
    except Exception:
        failed = ''
    log_has_error = any(line.lstrip().startswith('ERROR:') for line in log.splitlines())
    if failed not in ('', '0', '0.0') or log_has_error:
        raise IOError(f"SAS ODA {operation} reported a file-copy failure.\n{log}")
    return res

def _cleanup_remote_archive_paths(session, paths):
    paths = [str(path or '') for path in paths if str(path or '')]
    if not paths:
        return
    statements = []
    for index, path in enumerate(paths):
        fileref = f"c{index + 1:07d}"[-8:]
        statements.extend([
            f'filename {fileref} "{_sas_archive_quote(path)}";',
            'data _null_;',
            f"  if fexist('{fileref}') then rc=fdelete('{fileref}');",
            'run;',
            f'filename {fileref} clear;',
        ])
    try:
        session.submit('\n'.join(statements))
    except Exception:
        pass

def upload_files_archive(items, session_obj):
    """Upload one local ZIP, extract its generated members in SAS HOME, and verify sizes."""
    session, session_obj = get_session(session_obj)
    home, session_obj = get_sas_home(session_obj)
    home = str(home or '').rstrip('/')
    token = uuid.uuid4().hex[:12]
    archive_name = f"multigwas_upload_{token}.zip"
    local_archive = os.path.join(tempfile.gettempdir(), archive_name)
    remote_archive = f"{home}/{archive_name}"
    remote_archive_uploaded = False
    prepared = []
    reused_results = []
    remote_names = set()
    try:
        with zipfile.ZipFile(local_archive, 'w', compression=zipfile.ZIP_DEFLATED, allowZip64=True) as bundle:
            for index, item in enumerate(items):
                local_path = os.path.abspath(str(item.get('local_path', '') or ''))
                if not os.path.isfile(local_path):
                    raise FileNotFoundError(f"Upload source does not exist: {local_path}")
                remote_name = os.path.basename(local_path.replace('\\', '/'))
                if not remote_name:
                    raise ValueError(f"Could not determine remote basename for upload: {local_path}")
                if remote_name in remote_names:
                    raise ValueError(f"Archive upload has duplicate remote basename: {remote_name}")
                remote_names.add(remote_name)
                member = _archive_member_name(index, token)
                remote_path = f"{home}/{remote_name}"
                if bool(item.get('skip_if_same', True)):
                    try:
                        existing_info = run_fileinfo(session, remote_path)
                    except Exception:
                        existing_info = None
                    if _remote_file_matches_local_upload(existing_info, local_path):
                        print(
                            f"Archive upload manifest: {remote_name} already matches local size/timestamp; reusing it.",
                            flush=True,
                        )
                        reused_results.append({
                            'local_path': item.get('local_path', ''),
                            'remote_path': remote_path,
                            'archive_transfer': False,
                            'reused': True,
                        })
                        continue
                bundle.write(local_path, member)
                prepared.append({
                    'item': item,
                    'local_path': local_path,
                    'remote_name': remote_name,
                    'remote_path': remote_path,
                    'member': member,
                    'size': os.path.getsize(local_path),
                })
        if not prepared:
            return reused_results, session_obj
        if len(prepared) == 1 and "'" not in prepared[0]['remote_name']:
            entry = prepared[0]
            uploaded_path, session_obj = upload_file(
                entry['local_path'],
                session_obj,
                entry['item'].get('progress_label'),
                False,
            )
            if not uploaded_path or str(uploaded_path).startswith('PYTHON ERROR:'):
                raise IOError(str(uploaded_path or 'single pending upload returned no remote path'))
            reused_results.append({
                'local_path': entry['item'].get('local_path', ''),
                'remote_path': uploaded_path,
                'archive_transfer': False,
            })
            return reused_results, session_obj
        print(
            f"Archive upload: bundling {len(prepared)} files into one SASPy transfer "
            f"({os.path.getsize(local_archive):,} bytes).",
            flush=True,
        )
        uploaded_path, session_obj = upload_file(
            local_archive,
            session_obj,
            f"archive containing {len(prepared)} files",
            False,
        )
        if not uploaded_path or str(uploaded_path).startswith('PYTHON ERROR:'):
            raise IOError(str(uploaded_path or 'archive upload returned no remote path'))
        remote_archive = str(uploaded_path)
        remote_archive_uploaded = True
        statements = ['%let _mg_archive_error=0;']
        for index, entry in enumerate(prepared):
            zin = f"zi{index + 1:06d}"[-8:]
            zout = f"zo{index + 1:06d}"[-8:]
            statements.extend([
                f'filename {zout} "{_sas_archive_quote(entry["remote_path"])}" recfm=n;',
                'data _null_;',
                f"  if fexist('{zout}') then do;",
                f"    rc_delete=fdelete('{zout}');",
                '    if rc_delete ne 0 then do;',
                "      call symputx('_mg_archive_error','1','G');",
                f'      put "ERROR: Could not replace existing archive destination {entry["remote_name"]}: " rc_delete=;',
                '    end;',
                '  end;',
                'run;',
                f'filename {zout} clear;',
                f'filename {zin} ZIP "{_sas_archive_quote(remote_archive)}" member="{entry["member"]}";',
                f'filename {zout} "{_sas_archive_quote(entry["remote_path"])}" recfm=n;',
                'data _null_;',
                f'  infile {zin} lrecl=32767 recfm=f length=_mg_len eof=_mg_eof unbuf;',
                f'  file {zout} lrecl=32767 recfm=n;',
                '  input;',
                '  put _infile_ $varying32767. _mg_len;',
                '  return;',
                '  _mg_eof: stop;',
                'run;',
                f'filename {zin} clear;',
                f'filename {zout} clear;',
            ])
        _submit_archive_code(session, '\n'.join(statements), 'archive extraction')
        results = list(reused_results)
        for entry in prepared:
            info = run_fileinfo(session, entry['remote_path'])
            if not _remote_upload_size_ok(info, entry['size']):
                got = info.get('size') if isinstance(info, dict) else None
                raise IOError(
                    f"Extracted remote file size mismatch for {entry['remote_path']}: "
                    f"expected {entry['size']} bytes, got {got}"
                )
            results.append({
                'local_path': entry['item'].get('local_path', ''),
                'remote_path': entry['remote_path'],
                'archive_transfer': True,
            })
        print(f"Archive upload verified {len(results)} extracted SAS ODA files.", flush=True)
        return results, session_obj
    finally:
        if remote_archive_uploaded:
            _cleanup_remote_archive_paths(session, [remote_archive])
        try:
            if os.path.exists(local_archive):
                os.unlink(local_archive)
        except Exception:
            pass

def download_files_archive(items, session_obj):
    """Create one ZIP in SAS HOME, download it once, safely extract locally, and verify sizes."""
    session, session_obj = get_session(session_obj)
    home, session_obj = get_sas_home(session_obj)
    home = str(home or '').rstrip('/')
    token = uuid.uuid4().hex[:12]
    archive_name = f"multigwas_download_{token}.zip"
    remote_archive = f"{home}/{archive_name}"
    local_archive = os.path.join(tempfile.gettempdir(), archive_name)
    prepared = []
    local_parts = []
    staging_remote_paths = []
    local_destinations = set()
    try:
        for index, item in enumerate(items):
            requested_remote = str(item.get('remote_path', '') or '')
            info, session_obj = remote_file_info(requested_remote, session_obj)
            if not isinstance(info, dict) or not info.get('exists'):
                raise FileNotFoundError(f"Remote file does not exist in SAS ODA: {requested_remote}")
            local_path = str(item.get('local_path', '') or '')
            if not local_path.strip():
                local_path = os.path.basename(requested_remote)
            local_path = os.path.abspath(local_path)
            normalized_destination = os.path.normcase(local_path)
            if normalized_destination in local_destinations:
                raise ValueError(f"Archive download has duplicate local destination: {local_path}")
            local_destinations.add(normalized_destination)
            member = _archive_member_name(index, token)
            stage_path = f"{home}/{member}"
            staging_remote_paths.append(stage_path)
            prepared.append({
                'item': item,
                'remote_path': info.get('path') or requested_remote,
                'local_path': local_path,
                'member': member,
                'stage_path': stage_path,
                'size': int(info.get('size') or 0),
            })

        statements = ['%let _mg_archive_error=0;']
        statements.extend([
            f'filename mgzout "{_sas_archive_quote(remote_archive)}";',
            'data _null_;',
            "  if fexist('mgzout') then rc=fdelete('mgzout');",
            'run;',
            'filename mgzout clear;',
        ])
        for index, entry in enumerate(prepared):
            src = f"ds{index + 1:06d}"[-8:]
            dst = f"dt{index + 1:06d}"[-8:]
            statements.extend([
                f'filename {src} "{_sas_archive_quote(entry["remote_path"])}" recfm=n;',
                f'filename {dst} "{_sas_archive_quote(entry["stage_path"])}" recfm=n;',
                'data _null_;',
                f"  if fexist('{dst}') then rc_delete=fdelete('{dst}');",
                f"  rc=fcopy('{src}','{dst}');",
                '  if rc ne 0 then do;',
                "    call symputx('_mg_archive_error','1','G');",
                f'    put "ERROR: Could not stage remote archive member {entry["member"]}: " rc=;',
                '  end;',
                'run;',
                f'filename {src} clear;',
                f'filename {dst} clear;',
            ])
        statements.append('ods package(mgwpkg) open nopf;')
        for entry in prepared:
            statements.append(f'ods package(mgwpkg) add file="{_sas_archive_quote(entry["stage_path"])}";')
        statements.extend([
            'ods package(mgwpkg) publish archive',
            '  properties(',
            f'    archive_name="{_sas_archive_quote(archive_name)}"',
            f'    archive_path="{_sas_archive_quote(home)}"',
            '  );',
            'ods package(mgwpkg) close;',
            f'filename mgmeta ZIP "{_sas_archive_quote(remote_archive)}" member="PackageMetaData";',
            'data _null_;',
            "  if fexist('mgmeta') then rc=fdelete('mgmeta');",
            'run;',
            'filename mgmeta clear;',
        ])
        for index, entry in enumerate(prepared):
            stage = f"dx{index + 1:06d}"[-8:]
            statements.extend([
                f'filename {stage} "{_sas_archive_quote(entry["stage_path"])}";',
                'data _null_;',
                f"  if fexist('{stage}') then rc=fdelete('{stage}');",
                'run;',
                f'filename {stage} clear;',
            ])
        _submit_archive_code(session, '\n'.join(statements), 'archive creation')
        archive_info = run_fileinfo(session, remote_archive)
        if not isinstance(archive_info, dict) or not archive_info.get('exists') or int(archive_info.get('size') or 0) <= 0:
            raise IOError(f"SAS ODA did not create a non-empty download archive: {remote_archive}")
        print(
            f"Archive download: transferring {len(prepared)} files in one SASPy download "
            f"({int(archive_info.get('size') or 0):,} bytes).",
            flush=True,
        )
        downloaded, session_obj = download_file(remote_archive, local_archive, session_obj)
        if not downloaded:
            raise IOError(f"Archive download returned no local path for {remote_archive}")
        with zipfile.ZipFile(local_archive, 'r') as bundle:
            names = set(bundle.namelist())
            missing = [entry['member'] for entry in prepared if entry['member'] not in names]
            if missing:
                raise IOError(f"Downloaded archive is missing expected members: {', '.join(missing)}")
            for entry in prepared:
                local_dir = os.path.dirname(entry['local_path'])
                if local_dir:
                    os.makedirs(local_dir, exist_ok=True)
                fd, part_path = tempfile.mkstemp(prefix='.sas_oda_archive_', dir=(local_dir or '.'))
                os.close(fd)
                local_parts.append((part_path, entry['local_path']))
                with bundle.open(entry['member'], 'r') as source, open(part_path, 'wb') as target:
                    shutil.copyfileobj(source, target, length=1024 * 1024)
                actual_size = os.path.getsize(part_path)
                if actual_size != entry['size']:
                    raise IOError(
                        f"Downloaded archive member size mismatch for {entry['remote_path']}: "
                        f"expected {entry['size']} bytes, got {actual_size}"
                    )
        for part_path, final_path in local_parts:
            os.replace(part_path, final_path)
        local_parts = []
        results = [{
            'remote_path': entry['item'].get('remote_path', ''),
            'local_path': entry['local_path'],
            'archive_transfer': True,
        } for entry in prepared]
        print(f"Archive download verified and extracted {len(results)} local files.", flush=True)
        return results, session_obj
    finally:
        _cleanup_remote_archive_paths(session, [remote_archive] + staging_remote_paths)
        for part_path, _ in local_parts:
            try:
                if os.path.exists(part_path):
                    os.unlink(part_path)
            except Exception:
                pass
        try:
            if os.path.exists(local_archive):
                os.unlink(local_archive)
        except Exception:
            pass

import os

def dirlist(remote_path, session_obj):
    try:
        # Get the active session
        session, session_obj = get_session(session_obj)

        # listdir returns a list of filenames in the remote_path
        files = session.dirlist(resolve_remote_path(remote_path, session_obj))

        return files, session_obj

    except Exception as e:
        return f"PYTHON ERROR: {str(e)}", session_obj

def get_sas_home(session_obj):
    session, session_obj = get_session(session_obj)
    sashomepath = _session_home_value(session)
    return sashomepath, session_obj

END_PYTHON
;
$INLINE_PYTHON_SOURCE .= SAS_Local_Home::python_setup();
$INLINE_PYTHON_SOURCE .= SAS_Submit::python_setup();
$INLINE_PYTHON_SOURCE .= SAS_Java_Help::python_startup_diagnostics();

our @EXPORT_OK = qw(new run_code run_file upload_file download_file);

sub _runner_env_truthy {
    my ($value) = @_;
    return 0 unless defined $value;
    return $value =~ /^(?:1|true|yes|y|on)$/i ? 1 : 0;
}

sub _autoload_macros_enabled {
    return 0 if length(_windows_autocall_dir());
    return exists $ENV{SAS_ODA_AUTOLOAD_MACROS}
      ? _runner_env_truthy($ENV{SAS_ODA_AUTOLOAD_MACROS})
      : 1;
}

sub _windows_autocall_dir {
    my $profile = $ENV{SASPY_CFGNAME} || $ENV{SASPY_CONFIG_NAME} || 'oda';
    return '' unless $profile =~ /^(?:winlocal|winlocal_com)$/i;
    return $ENV{SAS_LOCAL_MACRO_DIR} // '';
}

sub _available_windows_autocall_dir {
    my ($directory) = @_;
    return '' unless length($directory) && $directory !~ /[\x00-\x1f]/;
    unless ($directory =~ m{^(?:[A-Za-z]:[\\/]|[/\\]{2})}) {
        my ($python) = _repo_python_env_for_session_server();
        $directory = _normalize_local_path_for_python(File::Spec->rel2abs($directory), $python);
    }
    opendir my $members, $directory or return '';
    while (defined(my $member = readdir $members)) {
        next unless $member =~ /\.sas\z/i;
        my $file = File::Spec->catfile($directory, $member);
        if (-f $file && -r $file) {
            closedir $members;
            return $directory;
        }
    }
    closedir $members;
    return '';
}

my $SERVER_HOST = '127.0.0.1';
my $SERVER_PORT = int($ENV{SAS_ODA_SESSION_PORT} // 8765);
my $SERVER_API_VERSION = '2026-11-12-persistent-archive';
my $SERVER_CONNECT_TIMEOUT_SECONDS = int($ENV{SAS_ODA_SESSION_CONNECT_TIMEOUT_SECONDS} // 5);
my $SERVER_CREATE_TIMEOUT_SECONDS  = int($ENV{SAS_ODA_SESSION_CREATE_TIMEOUT_SECONDS} // 60);
my $SERVER_FILEOP_TIMEOUT_SECONDS  = int($ENV{SAS_ODA_SESSION_FILEOP_TIMEOUT_SECONDS} // 20);
my $SERVER_METADATA_TIMEOUT_SECONDS = int($ENV{SAS_ODA_SESSION_METADATA_TIMEOUT_SECONDS} // 60);
my $SERVER_DELETE_TIMEOUT_SECONDS   = int($ENV{SAS_ODA_SESSION_DELETE_TIMEOUT_SECONDS} // 60);
my $SERVER_GETHOME_TIMEOUT_SECONDS  = int($ENV{SAS_ODA_SESSION_GETHOME_TIMEOUT_SECONDS} // 60);
my $SERVER_UPLOAD_TIMEOUT_SECONDS   = int($ENV{SAS_ODA_SESSION_UPLOAD_TIMEOUT_SECONDS} // 180);
my $SERVER_DOWNLOAD_TIMEOUT_SECONDS = int($ENV{SAS_ODA_SESSION_DOWNLOAD_TIMEOUT_SECONDS} // 180);
my $MACRO_HELPER_UPLOAD_TIMEOUT_SECONDS = int($ENV{SAS_ODA_MACRO_HELPER_UPLOAD_TIMEOUT_SECONDS} // 180);

sub _server_submit_timeout_seconds {
    if (exists $ENV{SAS_ODA_SESSION_SUBMIT_TIMEOUT_SECONDS}) {
        my $explicit = int($ENV{SAS_ODA_SESSION_SUBMIT_TIMEOUT_SECONDS} || 0);
        return $explicit > 0 ? $explicit : 0;
    }

    my $run_timeout = int($ENV{SAS_ODA_RUN_TIMEOUT_SECONDS} || 0);
    return 0 if $run_timeout <= 0;

    my $grace = int($ENV{SAS_ODA_RUN_TIMEOUT_GRACE_SECONDS} || 0);
    $grace = 0 if $grace < 0;
    return $run_timeout + $grace + 60;
}

sub _macro_bootstrap_transport_timeout_seconds {
    my $bootstrap_timeout = int($ENV{SAS_ODA_MACRO_BOOTSTRAP_TIMEOUT_SECONDS} // 420);
    return 0 if $bootstrap_timeout <= 0;

    my $grace = int($ENV{SAS_ODA_MACRO_BOOTSTRAP_RESPONSE_GRACE_SECONDS} // 120);
    $grace = 0 if $grace < 0;
    return $bootstrap_timeout + $grace;
}

sub _effective_persistent_submit_timeout_seconds {
    my (%args) = @_;
    my $load_macros = $args{load_macros} ? 1 : 0;
    my $timeout = _server_submit_timeout_seconds();
    return 0 if $timeout <= 0;

    if ($load_macros) {
        my $macro_timeout = _macro_bootstrap_transport_timeout_seconds();
        $timeout = $macro_timeout if $macro_timeout > $timeout;
    }
    return $timeout;
}

sub _upload_size_timeout_seconds {
    my ($size_bytes) = @_;
    return 0 unless $size_bytes > 0;
    my $size_mb = int(($size_bytes + 1024 * 1024 - 1) / (1024 * 1024));
    my $base_seconds = int($ENV{SAS_ODA_UPLOAD_TIMEOUT_BASE_SECONDS} // 300);
    my $per_mb_seconds = int($ENV{SAS_ODA_UPLOAD_TIMEOUT_SECONDS_PER_MB} // 10);
    $base_seconds = 0 if $base_seconds < 0;
    $per_mb_seconds = 0 if $per_mb_seconds < 0;
    return $base_seconds + $size_mb * $per_mb_seconds;
}

sub _bulk_upload_bytes {
    my ($payload) = @_;
    my $bytes = 0;
    for my $item (@{ $payload->{uploads} || [] }) {
        my $path = $item->{local_path};
        $bytes += (-s $path // 0) if defined($path) && -f $path;
    }
    return $bytes;
}

sub bulk_upload_timeout_seconds {
    my ($payload, $default_seconds) = @_;
    return 0 unless $default_seconds > 0;
    my $bytes = _bulk_upload_bytes($payload);
    return $default_seconds unless $bytes;
    my $estimate = _upload_size_timeout_seconds($bytes);
    my $configured = int($ENV{SAS_ODA_SESSION_UPLOAD_TIMEOUT_SECONDS} // 0);
    $estimate = $configured if $configured > $estimate;
    return $estimate > $default_seconds ? $estimate : $default_seconds;
}

sub _effective_upload_timeout_seconds {
    my (%args) = @_;
    my $requested_timeout = exists $args{timeout_seconds}
      ? int($args{timeout_seconds} || 0)
      : 0;
    return $requested_timeout if $requested_timeout > 0;

    if (!exists $ENV{SAS_ODA_SESSION_UPLOAD_TIMEOUT_SECONDS}) {
        my $run_timeout = int($ENV{SAS_ODA_RUN_TIMEOUT_SECONDS} || 0);
        return 0 if $run_timeout <= 0;
    }

    my $timeout = $SERVER_UPLOAD_TIMEOUT_SECONDS;
    my $local_path = $args{local_path} // '';
    my $size_bytes = $args{size_bytes} // (length($local_path) ? (-s $local_path // 0) : 0);
    my $size_based_timeout = _upload_size_timeout_seconds($size_bytes);
    $timeout = $size_based_timeout if $size_based_timeout > $timeout;

    return $timeout > 0 ? $timeout : $SERVER_UPLOAD_TIMEOUT_SECONDS;
}

sub _persistent_direct_upload_threshold_bytes {
    my $threshold = int($ENV{SAS_ODA_PERSISTENT_DIRECT_UPLOAD_THRESHOLD_BYTES} // (10 * 1024 * 1024));
    return $threshold > 0 ? $threshold : 0;
}

sub _should_use_direct_upload_for_persistent_session {
    my ($self, %args) = @_;
    return 0 unless $self->{persistent} && $self->{session_id};

    if (exists $ENV{SAS_ODA_FORCE_DIRECT_UPLOAD}) {
        return _runner_env_truthy($ENV{SAS_ODA_FORCE_DIRECT_UPLOAD}) ? 1 : 0;
    }

    my $threshold = _persistent_direct_upload_threshold_bytes();
    return 0 unless $threshold > 0;

    my $local_path = $args{local_path} // '';
    my $size_bytes = $args{size_bytes} // (length($local_path) ? (-s $local_path // 0) : 0);
    return $size_bytes >= $threshold;
}

sub _upload_skip_cache_path {
    return $ENV{SAS_ODA_UPLOAD_SKIP_CACHE_FILE}
      if defined($ENV{SAS_ODA_UPLOAD_SKIP_CACHE_FILE}) && length($ENV{SAS_ODA_UPLOAD_SKIP_CACHE_FILE});

    my $home = $ENV{HOME} || $ENV{USERPROFILE} || getcwd();
    return File::Spec->catfile($home, '.sas_oda_upload_skip_cache.json');
}

sub _load_upload_skip_cache {
    my $path = _upload_skip_cache_path();
    return {} unless defined($path) && length($path) && -s $path;
    open my $fh, '<', $path or return {};
    local $/;
    my $raw = <$fh>;
    close $fh;
    return {} unless defined $raw && length $raw;
    my $payload = eval { decode_json($raw) };
    return (ref($payload) eq 'HASH') ? $payload : {};
}

sub _save_upload_skip_cache {
    my ($cache) = @_;
    return unless ref($cache) eq 'HASH';
    my $path = _upload_skip_cache_path();
    return unless defined($path) && length($path);
    my ($vol, $dir, $file) = File::Spec->splitpath($path);
    my $base_dir = File::Spec->catpath($vol, $dir, '');
    if (defined($base_dir) && length($base_dir) && !-d $base_dir) {
        eval { require File::Path; File::Path::make_path($base_dir); 1; };
    }
    my $tmp = $path . '.tmp';
    open my $fh, '>', $tmp or return;
    print {$fh} encode_json($cache);
    close $fh;
    rename $tmp, $path;
}

sub _local_upload_signature {
    my ($local_path) = @_;
    return unless defined($local_path) && length($local_path) && -e $local_path;
    my @st = stat($local_path);
    return unless @st;
    return {
        size           => 0 + ($st[7] // 0),
        modified_epoch => defined($st[9])  ? int($st[9])  : undef,
        created_epoch  => defined($st[10]) ? int($st[10]) : undef,
    };
}

sub _cached_remote_file_matches_local_upload {
    my ($remote_info, $local_path) = @_;
    return 0 unless ref($remote_info) eq 'HASH' && ($remote_info->{exists} // 0);
    my $remote_path = $remote_info->{path} // '';
    return 0 unless length $remote_path;

    my $local_sig = _local_upload_signature($local_path);
    return 0 unless ref($local_sig) eq 'HASH';

    my $remote_size = $remote_info->{size};
    return 0 unless defined $remote_size;
    return 0 unless int($remote_size) == int($local_sig->{size} // -1);

    my $cache = _load_upload_skip_cache();
    my $entry = (ref($cache) eq 'HASH') ? $cache->{$remote_path} : undef;
    return 0 unless ref($entry) eq 'HASH';
    return 0 unless defined($entry->{size}) && int($entry->{size}) == int($local_sig->{size} // -1);

    if (defined($entry->{created_epoch}) && defined($local_sig->{created_epoch})) {
        return 1 if abs(int($entry->{created_epoch}) - int($local_sig->{created_epoch})) <= 2;
    }
    if (defined($entry->{modified_epoch}) && defined($local_sig->{modified_epoch})) {
        return 1 if abs(int($entry->{modified_epoch}) - int($local_sig->{modified_epoch})) <= 2;
    }
    return 0;
}

sub _remember_uploaded_file_match {
    my ($remote_path, $local_path) = @_;
    return unless defined($remote_path) && length($remote_path);
    my $local_sig = _local_upload_signature($local_path);
    return unless ref($local_sig) eq 'HASH';
    my $cache = _load_upload_skip_cache();
    $cache = {} unless ref($cache) eq 'HASH';
    $cache->{$remote_path} = {
        size           => $local_sig->{size},
        created_epoch  => $local_sig->{created_epoch},
        modified_epoch => $local_sig->{modified_epoch},
        local_path     => $local_path,
        updated_epoch  => time(),
    };
    _save_upload_skip_cache($cache);
}

# NOTE: This embedded copy is only written to disk when sas_oda_session_server.py
# is missing. Keep it in sync with the standalone sas_oda_session_server.py file.
my $SERVER_PY = <<'END_SERVER_PY';
#!/usr/bin/env python3
import socket, threading, json, struct, time, sys, traceback
from saspy import SASsession
import os
import shutil
import tempfile
from datetime import datetime
HOST = '127.0.0.1'
PORT = int(os.environ.get('SAS_ODA_SESSION_PORT', '8765'))
SERVER_API_VERSION = '2026-11-12-persistent-archive'
sessions = {}
session_macros_loaded = {}
session_macro_bootstrap_warning = {}
session_macro_bootstrap_meta = {}
lock = threading.Lock()
LOG_PATH = os.environ.get('SAS_ODA_SESSION_DEBUG_LOG') or os.path.join(os.path.dirname(__file__), 'sas_oda_session_server.log')
STATUS_FILE = os.environ.get('SAS_ODA_STATUS_FILE') or ''
LOAD_MACROS_CODE = '''
%macro _pipeline_bootstrap_macros;
%global _pipeline_macro_bootstrap_ok _pipeline_macro_boot_skipped _pipeline_debug_macro_exists;
%let _pipeline_macro_bootstrap_ok=0;
%let _pipeline_macro_boot_skipped=0;
%let _pipeline_debug_macro_exists=%sysmacexist(debug_macro);
%let _home=%sysfunc(pathname(HOME));
%let _macro_home=&_home/Macros;
%let _pipeline_opt_mprint=%sysfunc(getoption(mprint,keyword));
%let _pipeline_opt_mlogic=%sysfunc(getoption(mlogic,keyword));
%let _pipeline_opt_symbolgen=%sysfunc(getoption(symbolgen,keyword));
%let _pipeline_opt_notes=%sysfunc(getoption(notes,keyword));
%let _pipeline_opt_source=%sysfunc(getoption(source,keyword));
%let _pipeline_opt_source2=%sysfunc(getoption(source2,keyword));
options nomprint nomlogic nosymbolgen nonotes nosource nosource2;
%if %sysfunc(fileexist("&_home/importallmacros_ue.sas")) %then %do;
    %include "&_home/importallmacros_ue.sas";
%end;
%else %if %sysfunc(fileexist("&_macro_home/importallmacros_ue.sas")) %then %do;
    %include "&_macro_home/importallmacros_ue.sas";
%end;
%else %do;
    filename M url "https://raw.githubusercontent.com/chengzhongshan/COVID19_GWAS_Analyzer/main/Macros/importallmacros_ue.sas";
    %include M;
    filename M clear;
%end;
%if %sysmacexist(importallmacros_ue) %then %do;
    %importallmacros_ue(MacroDir=&_macro_home,fileRgx=.,verbose=0);
    %let _pipeline_macro_bootstrap_ok=1;
%end;
options &_pipeline_opt_mprint &_pipeline_opt_mlogic &_pipeline_opt_symbolgen &_pipeline_opt_notes &_pipeline_opt_source &_pipeline_opt_source2;
%put NOTE: PIPELINE_DEBUG_MACRO_EXISTS=&_pipeline_debug_macro_exists (diagnostic only, SAS ODA may preload DEBUG_MACRO);
%put NOTE: PIPELINE_MACRO_BOOTSTRAP_SKIPPED=&_pipeline_macro_boot_skipped;
%put NOTE: PIPELINE_MACRO_BOOTSTRAP_OK=&_pipeline_macro_bootstrap_ok;
%mend;
%_pipeline_bootstrap_macros;
'''
SUBMIT_HEARTBEAT_SECONDS = max(0, int(os.environ.get('SAS_ODA_SUBMIT_HEARTBEAT_SECONDS', '20') or '20'))
MACRO_BOOTSTRAP_TIMEOUT_SECONDS = max(0, int(os.environ.get('SAS_ODA_MACRO_BOOTSTRAP_TIMEOUT_SECONDS', '420') or '420'))
def iter_saspy_cfg_names():
    preferred = os.environ.get('SASPY_CFGNAME') or os.environ.get('SASPY_CONFIG_NAME')
    if preferred:
        yield preferred
        return
    for name in ('oda', 'default'):
        yield name
def open_sas_session():
    last_exc = None
    for cfgname in iter_saspy_cfg_names():
        try:
            return SASsession(cfgname=cfgname, results='html', cfgfile=os.environ.get('SASPY_CFGFILE') or None)
        except Exception as exc:
            last_exc = exc
    if last_exc is not None:
        if os.environ.get('SASPY_CFGNAME') or os.environ.get('SASPY_CONFIG_NAME'):
            raise last_exc
        try:
            return SASsession(results='html', cfgfile=os.environ.get('SASPY_CFGFILE') or None)
        except Exception:
            raise last_exc
    return SASsession(results='html', cfgfile=os.environ.get('SASPY_CFGFILE') or None)
def log_event(message):
    stamp = datetime.now().strftime('%Y-%m-%d %H:%M:%S')
    line = f"[{stamp}] {message}\n"
    try:
        with open(LOG_PATH, 'a', encoding='utf-8') as fh:
            fh.write(line)
    except Exception:
        pass

def status_timestamp():
    return time.strftime('%Y-%m-%d %H:%M:%S', time.localtime())

def artifact_path_for_suffix(suffix):
    if STATUS_FILE and STATUS_FILE.endswith('.run.status.json'):
        return STATUS_FILE[:-len('.run.status.json')] + suffix
    base_dir = os.path.dirname(STATUS_FILE) if STATUS_FILE else os.getcwd()
    return os.path.join(base_dir or os.getcwd(), suffix.lstrip('.'))

def _coerce_epoch(value):
    if value is None:
        return None
    if isinstance(value, (int, float)):
        return int(value)
    text = str(value).strip()
    if not text:
        return None
    text = ' '.join(text.split())
    for fmt in (
        '%d%b%Y:%H:%M:%S',
        '%d%b%Y:%H:%M',
        '%d%b%Y %H:%M:%S',
        '%d%b%Y %H:%M',
        '%Y-%m-%d %H:%M:%S',
        '%Y-%m-%d %H:%M',
        '%m/%d/%Y %H:%M:%S',
        '%m/%d/%Y %H:%M',
        '%a, %d %b %Y %H:%M:%S',
    ):
        try:
            return int(datetime.strptime(text, fmt).timestamp())
        except Exception:
            pass
    try:
        return int(datetime.fromisoformat(text).timestamp())
    except Exception:
        return None

def _local_file_metadata(local_path):
    stat = os.stat(local_path)
    created_epoch = None
    modified_epoch = None
    try:
        created_epoch = int(os.path.getctime(local_path))
    except Exception:
        pass
    try:
        modified_epoch = int(os.path.getmtime(local_path))
    except Exception:
        pass
    return {
        'size': int(stat.st_size),
        'created_epoch': created_epoch,
        'modified_epoch': modified_epoch,
    }

def _remote_file_matches_local_upload(remote_info, local_path):
    if not isinstance(remote_info, dict) or not remote_info.get('exists'):
        return False
    try:
        local_meta = _local_file_metadata(local_path)
    except Exception:
        return False
    remote_size = remote_info.get('size')
    if remote_size is None:
        return False
    try:
        if int(remote_size) != int(local_meta.get('size') or 0):
            return False
    except Exception:
        return False
    created_remote = remote_info.get('created_epoch')
    created_local = local_meta.get('created_epoch')
    if created_remote is not None and created_local is not None:
        try:
            return abs(int(created_remote) - int(created_local)) <= 2
        except Exception:
            pass

    modified_remote = remote_info.get('modified_epoch')
    modified_local = local_meta.get('modified_epoch')
    if modified_remote is not None and modified_local is not None:
        try:
            return abs(int(modified_remote) - int(modified_local)) <= 2
        except Exception:
            pass

    return False

def _remote_upload_size_ok(remote_info, expected_size):
    if not isinstance(remote_info, dict) or not remote_info.get('exists'):
        return False
    remote_size = remote_info.get('size')
    if remote_size is None:
        return False
    try:
        return int(remote_size) == int(expected_size or 0)
    except Exception:
        return False

def _stage_upload_source(local_path, remote_name):
    suffix = os.path.splitext(remote_name or '')[1] or '.tmp'
    fd, staged_path = tempfile.mkstemp(prefix='sas_upload_stage_', suffix=suffix)
    os.close(fd)
    shutil.copy2(local_path, staged_path)
    return staged_path

def write_text_artifact(path, text):
    if not path:
        return
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
    except Exception:
        pass
    with open(path, 'w', encoding='utf-8') as fh:
        fh.write(text or '')
def create_session(session_id):
    log_event(f"create_session start session_id={session_id}")
    sess = open_session_with_diagnostics(open_sas_session)
    configure_local_templates(sess)
    session_macros_loaded[session_id] = False
    session_macro_bootstrap_warning[session_id] = False
    session_macro_bootstrap_meta[session_id] = {}
    log_event(f"create_session done session_id={session_id}")
    return sess

def ensure_macros_loaded(session_id, sess, progress_callback=None):
    if session_macros_loaded.get(session_id):
        return ''
    log_event(f"macro_bootstrap start session_id={session_id}")
    bootstrap_started_at = status_timestamp()
    bootstrap_started_epoch = time.time()
    bootstrap_log_path = artifact_path_for_suffix(f'.macro_bootstrap.{session_id or "default"}.log.txt')
    write_text_artifact(
        bootstrap_log_path,
        "\n".join([
            f"Session ID: {session_id}",
            f"Bootstrap Start: {bootstrap_started_at}",
            "Bootstrap End: ",
            "Elapsed Seconds: ",
            "Bootstrap OK: ",
            "Debug Macro Preexisted (diagnostic only): ",
            "Bootstrap Skipped: ",
            "Warning: ",
            "Status: running",
            "",
            "=== SAS Macro Bootstrap Log ===",
            "",
        ])
    )
    print(f"[{session_id}] SAS ODA macro bootstrap started at {bootstrap_started_at}", flush=True)
    if callable(progress_callback):
        progress_callback({
            'status': 'progress',
            'kind': 'macro_bootstrap_started',
            'label': 'SAS ODA macro bootstrap',
            'session_id': session_id,
            'started_at': bootstrap_started_at,
        })
    res = submit_with_heartbeat(
        sess,
        LOAD_MACROS_CODE,
        session_id,
        label="SAS ODA macro bootstrap",
        timeout_seconds=MACRO_BOOTSTRAP_TIMEOUT_SECONDS,
        progress_callback=progress_callback,
    )
    macro_log = res.get('LOG', '')
    bootstrap_ok = ''
    debug_macro_exists = ''
    bootstrap_skipped = ''
    try:
        bootstrap_ok = str(sess.symget('_pipeline_macro_bootstrap_ok') or '').strip()
        debug_macro_exists = str(sess.symget('_pipeline_debug_macro_exists') or '').strip()
        bootstrap_skipped = str(sess.symget('_pipeline_macro_boot_skipped') or '').strip()
    except Exception:
        bootstrap_ok = ''
        debug_macro_exists = ''
        bootstrap_skipped = ''
    if not bootstrap_ok and 'PIPELINE_MACRO_BOOTSTRAP_OK=1' in macro_log:
        bootstrap_ok = '1'
    if not debug_macro_exists and 'PIPELINE_DEBUG_MACRO_EXISTS=1' in macro_log:
        debug_macro_exists = '1'
    if not bootstrap_skipped and 'PIPELINE_MACRO_BOOTSTRAP_SKIPPED=1' in macro_log:
        bootstrap_skipped = '1'
    warning = bootstrap_ok != '1'
    bootstrap_finished_at = status_timestamp()
    bootstrap_elapsed_seconds = round(time.time() - bootstrap_started_epoch, 2)
    write_text_artifact(
        bootstrap_log_path,
        "\n".join([
            f"Session ID: {session_id}",
            f"Bootstrap Start: {bootstrap_started_at}",
            f"Bootstrap End: {bootstrap_finished_at}",
            f"Elapsed Seconds: {bootstrap_elapsed_seconds}",
            f"Bootstrap OK: {bootstrap_ok or '0'}",
            f"Debug Macro Preexisted (diagnostic only): {debug_macro_exists or '0'}",
            f"Bootstrap Skipped: {bootstrap_skipped or '0'}",
            f"Warning: {1 if warning else 0}",
            "",
            "=== SAS Macro Bootstrap Log ===",
            macro_log or '',
        ]) + "\n"
    )
    session_macro_bootstrap_meta[session_id] = {
        'started_at': bootstrap_started_at,
        'finished_at': bootstrap_finished_at,
        'elapsed_seconds': bootstrap_elapsed_seconds,
        'ok': bootstrap_ok or '0',
        'debug_macro_exists': debug_macro_exists or '0',
        'skipped': bootstrap_skipped or '0',
        'warning': bool(warning),
        'log_path': bootstrap_log_path,
    }
    print(
        f"[{session_id}] SAS ODA macro bootstrap finished at {bootstrap_finished_at} "
        f"(elapsed {bootstrap_elapsed_seconds}s, ok={bootstrap_ok or '0'}, "
        f"debug_macro_exists={debug_macro_exists or '0'}, skipped={bootstrap_skipped or '0'})",
        flush=True,
    )
    print(f"[{session_id}] Bootstrap-only SAS log saved to: {bootstrap_log_path}", flush=True)
    session_macro_bootstrap_warning[session_id] = warning
    if warning:
        print(f"[{session_id}] WARNING: Macro load may have failed - check log above", flush=True)
        log_event(f"macro_bootstrap warning session_id={session_id}")
    if callable(progress_callback):
        progress_callback({
            'status': 'progress',
            'kind': 'macro_bootstrap_finished',
            'label': 'SAS ODA macro bootstrap',
            'session_id': session_id,
            'finished_at': bootstrap_finished_at,
            'elapsed_seconds': bootstrap_elapsed_seconds,
            'ok': bootstrap_ok or '0',
            'debug_macro_exists': debug_macro_exists or '0',
            'skipped': bootstrap_skipped or '0',
            'warning': bool(warning),
        })
    session_macros_loaded[session_id] = bootstrap_ok == '1'
    log_event(f"macro_bootstrap done session_id={session_id}")
    return macro_log

def env_truthy(value):
    return str(value or '').strip().lower() in ('1', 'true', 'yes', 'y', 'on')

def format_elapsed(seconds):
    seconds = max(0, int(seconds or 0))
    hrs, rem = divmod(seconds, 3600)
    mins, secs = divmod(rem, 60)
    if hrs:
        return f"{hrs}h {mins}m {secs}s"
    if mins:
        return f"{mins}m {secs}s"
    return f"{secs}s"

def print_submit_heartbeat(label, elapsed_seconds):
    sys.stderr.write(f"{label} is still running in SAS ODA... elapsed {format_elapsed(elapsed_seconds)}\n")
    sys.stderr.flush()

def send_framed_json(conn, payload):
    out = json.dumps(payload).encode('utf-8')
    conn.sendall(len(out).to_bytes(8, 'big') + out)

def submit_with_heartbeat(sess, sas_code, session_id, label=None, timeout_seconds=None, progress_callback=None):
    display_label = f"{label or 'SAS ODA job'} [{session_id}]"
    if SUBMIT_HEARTBEAT_SECONDS <= 0:
        return submit_user_code(sess, sas_code)

    holder = {}
    done = threading.Event()

    def _worker():
        try:
            holder['res'] = submit_user_code(sess, sas_code)
        except BaseException as exc:
            holder['err'] = exc
            holder['tb'] = traceback.format_exc()
        finally:
            done.set()

    worker = threading.Thread(target=_worker, daemon=True)
    worker.start()

    start = time.time()
    last_heartbeat = start
    while not done.wait(1.0):
        now = time.time()
        if timeout_seconds and now - start >= timeout_seconds:
            log_event(f"submit timeout label={display_label} session_id={session_id} elapsed={int(now - start)}s")
            raise TimeoutError(
                f"{display_label} timed out after {int(timeout_seconds)}s. "
                "The local SASPy/IOM bridge may still be blocked inside SAS ODA and will be restarted."
            )
        if now - last_heartbeat >= SUBMIT_HEARTBEAT_SECONDS:
            print_submit_heartbeat(display_label, now - start)
            log_event(f"submit heartbeat label={display_label} session_id={session_id} elapsed={int(now - start)}s")
            if callable(progress_callback):
                progress_callback({
                    'status': 'progress',
                    'kind': 'submit_heartbeat',
                    'label': display_label,
                    'session_id': session_id,
                    'elapsed_seconds': int(now - start),
                })
            last_heartbeat = now

    worker.join()
    if 'err' in holder:
        detail = holder.get('tb') or repr(holder['err'])
        raise RuntimeError(detail)
    return holder.get('res', {})

def ensure_session(session_id):
    if session_id not in sessions:
        with lock:
            if session_id not in sessions:
                log_event(f"ensure_session create_missing session_id={session_id}")
                sess = create_session(session_id)
                sessions[session_id] = sess
    else:
        log_event(f"ensure_session reuse session_id={session_id}")
    return sessions[session_id]

def session_home(sess):
    if getattr(sess, '_pipeline_local_home', ''):
        return sess._pipeline_local_home
    if getattr(sess, '_pipeline_detected_home', ''):
        return sess._pipeline_detected_home
    cfg = getattr(getattr(sess, '_io', None), 'sascfg', None)
    hosts = getattr(cfg, 'iomhost', ()) or ()
    hosts = [hosts] if isinstance(hosts, str) else hosts
    is_oda = any(str(host).lower().rstrip('.').endswith('.oda.sas.com') for host in hosts)
    if not is_oda:
        # A local Windows/STDIO session must not inherit an ODA account's
        # /home/user destination from the client's auth file or SYSUSERID.
        sess.submit(r"""
%global _mg_homepath;
%let _mg_homepath=;
data _null_;
  length _mg_path $4096;
  array _mg_candidates[6] $4096 _temporary_;
  if symexist('_USERHOME') then _mg_candidates[1]=symget('_USERHOME');
  if fileref('HOME')=0 then _mg_candidates[2]=pathname('HOME');
  if upcase(symget('SYSSCP'))='WIN' then do;
    _mg_candidates[3]=sysget('USERPROFILE');
    _mg_candidates[4]=cats(sysget('HOMEDRIVE'),sysget('HOMEPATH'));
  end;
  else _mg_candidates[3]=sysget('HOME');
  _mg_candidates[6]=pathname('WORK');
  do _mg_i=1 to dim(_mg_candidates);
    _mg_path=_mg_candidates[_mg_i];
    if not missing(_mg_path) then do;
      _mg_rc=filename('mghome',strip(_mg_path));
      _mg_did=dopen('mghome');
      if _mg_did>0 then do;
        _mg_rc=dclose(_mg_did);
        call symputx('_mg_homepath',strip(_mg_path),'G');
        _mg_rc=filename('HOME',strip(_mg_path));
        leave;
      end;
    end;
  end;
  _mg_rc=filename('mghome');
run;
""", results='text')
        detected = str(sess.symget('_mg_homepath') or '').strip()
        if not detected:
            raise RuntimeError('SAS did not provide an accessible HOME directory; configure dir4local_sas_home explicitly.')
        sess._pipeline_detected_home = detected
        return detected
    userid = str(getattr(cfg, 'omruser', '') or '').strip()
    authkey = str(getattr(cfg, 'authkey', '') or '').strip()
    if not userid:
        authfile = os.path.join(os.path.expanduser('~'), '_authinfo' if os.name == 'nt' else '.authinfo')
        try:
            with open(authfile, 'r', encoding='utf-8') as handle:
                for line in handle:
                    fields = line.split()
                    if len(fields) == 5 and (not authkey or fields[0] == authkey) and fields[1] == 'user' and fields[3] == 'password':
                        userid = fields[2]
                        break
        except OSError:
            pass
    home_user = userid.split('@', 1)[0]
    if home_user and home_user.lower() not in ('admin', 'root') and all(c.isalnum() or c in '._-' for c in home_user):
        return f"/home/{home_user}"
    sess.submit(r'''
%global _mg_homepath;
%let _mg_homepath=;
%if %symexist(_USERHOME) %then %let _mg_homepath=%superq(_USERHOME);
%if %superq(_mg_homepath)= %then %let _mg_homepath=%sysget(HOME);
%if %superq(_mg_homepath)= %then %let _mg_homepath=%sysfunc(pathname(HOME));
''', results='text')
    userid = str(sess.symget('SYSUSERID') or '').strip()
    home_user = userid.split('@', 1)[0]
    if home_user and home_user.lower() not in ('admin', 'root') and all(c.isalnum() or c in '._-' for c in home_user):
        return f"/home/{home_user}"
    return str(sess.symget('_mg_homepath') or '').strip()

def resolve_remote_path(remote_path, sess):
    if remote_path == '~':
        return session_home(sess)
    if remote_path.startswith('~/'):
        remote_path = f"{session_home(sess)}/{remote_path[2:]}"
    return remote_path

def join_remote_path(remote_dir, remote_file):
    remote_dir = str(remote_dir or '')
    remote_file = str(remote_file or '')
    if remote_dir in ('', '.'):
        return remote_file
    if remote_dir == '/':
        return f"/{remote_file.lstrip('/')}"
    return f"{remote_dir.rstrip('/')}/{remote_file.lstrip('/')}"

def normalize_delete_target(remote_file, remote_dir, sess):
    remote_file = str(remote_file or '')
    remote_dir = str(remote_dir or '')
    if remote_file.startswith('~/') or remote_file.startswith('/'):
        remote_path = resolve_remote_path(remote_file, sess)
        return os.path.basename(remote_path), os.path.dirname(remote_path) or '/'
    if not remote_dir or str(remote_dir).strip() in ('', '.'):
        return remote_file, session_home(sess)
    if str(remote_dir).strip() == '~':
        return remote_file, session_home(sess)
    if remote_dir.startswith('~/'):
        return remote_file, resolve_remote_path(remote_dir, sess)
    return remote_file, remote_dir

def run_fileinfo(sess, remote_path):
    import re
    remote_path = resolve_remote_path(remote_path, sess)
    safe_path = remote_path.replace('"', '""')
    sas_code = f"""
    filename myfile "{safe_path}";
    data _null_;
        length _size $64 _created $128 _modified $128;
        length _exists_flag 8;
        _exists_flag = fexist('myfile');
        if _exists_flag then do;
            call symputx('_remote_exists','1','G');
            fid = fopen('myfile','I',1,'B');
            if fid > 0 then do;
                _size = compress(finfo(fid,'File Size (bytes)'));
                if missing(_size) then _size = compress(finfo(fid,'File Size'));
                _created = strip(finfo(fid,'Create Time'));
                if missing(_created) then _created = strip(finfo(fid,'Created'));
                _modified = strip(finfo(fid,'Last Modified'));
                if missing(_modified) then _modified = strip(finfo(fid,'Last Modified Time'));
                if missing(_modified) then _modified = strip(finfo(fid,'Modification Time'));
                rc = fclose(fid);
            end;
            call symputx('_remote_size', _size, 'G');
            call symputx('_remote_created', _created, 'G');
            call symputx('_remote_modified', _modified, 'G');
        end;
        else do;
            call symputx('_remote_exists','0','G');
            call symputx('_remote_size', '', 'G');
            call symputx('_remote_created', '', 'G');
            call symputx('_remote_modified', '', 'G');
        end;
    run;
    """
    # Return all metadata in the same text response: symget would submit
    # four additional SAS programs, particularly costly over IOM/ODA.
    for key in ('exists', 'size', 'created', 'modified'):
        sas_code += f'\n%put MCP4SAS_META_{key.upper()}=%superq(_remote_{key});'
    result = sess.submit(sas_code, results='text')
    log = str((result or {}).get('LOG', '') or '')
    if re.search(r'^\s*ERROR(?:\s+\d+[-:]|:)', log, re.M):
        raise RuntimeError('SAS file metadata query failed:\n' + log)
    metadata = dict(re.findall(r'^MCP4SAS_META_(EXISTS|SIZE|CREATED|MODIFIED)=([^\r\n]*)', log, re.M))
    if set(metadata) != {'EXISTS', 'SIZE', 'CREATED', 'MODIFIED'}:
        raise RuntimeError('Incomplete SAS file metadata response')
    exists, size, created, modified = (metadata[k].strip() for k in ('EXISTS', 'SIZE', 'CREATED', 'MODIFIED'))
    exists_text = str(exists).strip() if exists is not None else ''
    size_text = str(size).strip() if size is not None else ''
    size_val = int(size_text) if size_text.isdigit() else None
    created = str(created).strip() if created is not None and str(created).strip() else None
    modified = str(modified).strip() if modified is not None and str(modified).strip() else None
    exists_flag = (
        exists_text not in ('', '0', '0.0', 'false', 'False', 'FALSE')
        or size_val is not None
        or created is not None
        or modified is not None
    )
    return {
        'exists': exists_flag,
        'size': size_val,
        'path': remote_path,
        'created': created,
        'modified': modified,
        'created_epoch': _coerce_epoch(created),
        'modified_epoch': _coerce_epoch(modified),
    }

def run_delete(sess, remote_file, remote_dir):
    remote_file, remote_dir = normalize_delete_target(remote_file, remote_dir, sess)
    remote_path = join_remote_path(remote_dir, remote_file)
    safe_path = remote_path.replace('"', '""')
    sas_code = f"""
    filename myfile "{safe_path}";
    data _null_;
        rc = fdelete("myfile");
    run;
    """
    return sess.submit(sas_code, results='text')

def print_upload_progress(label, transferred, total, done=False):
    total = max(int(total or 0), 1)
    transferred = max(0, min(int(transferred or 0), total))
    pct = int((transferred * 100) / total)
    bar_width = 24
    filled = min(bar_width, int((pct * bar_width) / 100))
    bar = '#' * filled + '-' * (bar_width - filled)
    msg = f"{label} [{bar}] {pct:3d}% ({transferred:,}/{total:,} bytes)"
    stream = sys.stderr
    if done:
        stream.write(msg + "\n")
    else:
        stream.write(msg + "\r")
    stream.flush()

def poll_local_file_progress(local_path, total_size, stop_event, label):
    # The caller reports 0% at startup and 100% after checking the size.
    last_pct = 0
    try:
        while not stop_event.is_set():
            try:
                size = os.path.getsize(local_path) if os.path.exists(local_path) else 0
                pct = int((size * 100) / max(int(total_size or 1), 1))
                if last_pct < pct < 100 and not stop_event.is_set():
                    print_upload_progress(label, size, total_size, done=False)
                    last_pct = pct
            except Exception:
                pass
            stop_event.wait(1.5)
    finally:
        pass

def poll_remote_upload_progress(session_id, remote_path, local_size, stop_event, label=None):
    poll_sess = None
    # The caller reports 0% at startup and 100% after checking the size.
    last_pct = 0
    progress_label = label or f"Upload progress [{session_id}]"
    try:
        while not stop_event.is_set():
            try:
                if poll_sess is None:
                    poll_sess = open_sas_session()
                info = run_fileinfo(poll_sess, remote_path)
                size = info.get('size') or 0
                pct = int((size * 100) / max(int(local_size or 1), 1))
                if last_pct < pct < 100 and not stop_event.is_set():
                    print_upload_progress(progress_label, size, local_size, done=False)
                    last_pct = pct
            except Exception:
                pass
            stop_event.wait(3.0)
    finally:
        try:
            if poll_sess is not None:
                poll_sess.endsas()
        except Exception:
            pass

def submit_result_has_visible_content(res):
    if not isinstance(res, dict):
        return False
    log = str(res.get('LOG', '') or '')
    lst = str(res.get('LST', '') or '')
    return bool(log.strip() or lst.strip())

def probe_session_after_empty_submit(sess):
    try:
        probe = sess.submit("%put PIPELINE_POST_SUBMIT_PING;", results='text')
        probe_log = str((probe or {}).get('LOG', '') or '')
        if 'PIPELINE_POST_SUBMIT_PING' in probe_log:
            return True, ''
        probe_lst = str((probe or {}).get('LST', '') or '')
        if probe_log.strip() or probe_lst.strip():
            return True, probe_log or probe_lst
        return False, 'Probe submit after empty result also returned no visible log/listing content.'
    except BaseException as exc:
        detail = traceback.format_exc()
        return False, f"{type(exc).__name__}: {exc}\n{detail}"

def with_retry(session_id, fn, retry_session_loss=True):
    try:
        sess = ensure_session(session_id)
        return fn(sess)
    except Exception as e:
        err = str(e)
        log_event(f"with_retry error session_id={session_id} err={err}")
        if retry_session_loss and ('No SAS process attached' in err or 'SAS process has terminated' in err):
            with lock:
                log_event(f"with_retry recreating session_id={session_id}")
                sess = create_session(session_id)
                sessions[session_id] = sess
            return fn(sess)
        raise








def handle_client(conn, addr):
    try:
        hdr = conn.recv(8)
        if not hdr:
            return
        n = int.from_bytes(hdr, 'big')
        data = b''
        while len(data) < n:
            chunk = conn.recv(n - len(data))
            if not chunk:
                break
            data += chunk
        req = json.loads(data.decode('utf-8'))
        cmd = req.get('cmd')
        session_id = req.get('session_id')
        log_event(f"request cmd={cmd} session_id={session_id} from={addr[0]}:{addr[1]}")
        if session_id and req.get('local_home'):
            # The root belongs to this request/session, not the server process
            # environment inherited from whichever CLI launched it first.
            with lock:
                if session_id not in sessions:
                    sessions[session_id] = create_session(session_id)
                setup_started = time.monotonic()
                home_changed = getattr(sessions[session_id], '_pipeline_local_home', '') != str(req['local_home']).replace('\\', '/')
                configure_local_home(sessions[session_id], req['local_home'])
                log_event(f"local_home session_id={session_id} changed={home_changed} elapsed_seconds={time.monotonic() - setup_started:.3f}")
        if cmd == 'ping':
            resp = {'status':'ok', 'server_api_version': SERVER_API_VERSION, 'pid': os.getpid(), 'runtime_revision':'2026-11-22-efficient-submit'}
        elif cmd == 'shutdown':
            resp = {'status':'ok', 'msg':'shutting_down', 'server_api_version': SERVER_API_VERSION, 'pid': os.getpid()}
            out = json.dumps(resp).encode('utf-8')
            conn.sendall(len(out).to_bytes(8,'big') + out)
            log_event("shutdown requested")
            def _exit_soon():
                time.sleep(0.2)
                os._exit(0)
            threading.Thread(target=_exit_soon, daemon=True).start()
            return
        elif cmd == 'create':
            with lock:
                if session_id in sessions:
                    resp = {'status':'ok', 'msg':'exists'}
                    log_event(f"create exists session_id={session_id}")
                else:
                    try:
                        create_started = time.time()
                        sess = create_session(session_id)
                        sessions[session_id] = sess
                        create_elapsed_seconds = round(time.time() - create_started, 2)
                        resp = {'status':'ok', 'msg':'created', 'macro_log':'', 'create_elapsed_seconds':create_elapsed_seconds}
                        log_event(f"create created session_id={session_id} elapsed={create_elapsed_seconds}s")
                    except Exception as e:
                        resp = {'status':'error','error':f"Session create failed: {str(e)}"}
                        log_event(f"create error session_id={session_id} err={e}")
        elif cmd == 'submit':
            try:
                load_macros = req.get('load_macros')
                if load_macros is None:
                    load_macros = env_truthy(os.environ.get('SAS_ODA_AUTOLOAD_MACROS', '1'))
                macro_log = ''
                macro_warning = False
                macro_meta = {}
                def _submit(sess):
                    nonlocal macro_log, macro_warning, macro_meta
                    if load_macros:
                        bootstrap_ran = not bool(session_macros_loaded.get(session_id, False))
                        macro_log = ensure_macros_loaded(
                            session_id,
                            sess,
                            progress_callback=lambda payload: send_framed_json(conn, payload),
                        ) or ''
                        if bootstrap_ran:
                            macro_warning = bool(session_macro_bootstrap_warning.get(session_id, False))
                            macro_meta = dict(session_macro_bootstrap_meta.get(session_id, {}) or {})
                    res = submit_with_heartbeat(
                        sess,
                        req.get('code',''),
                        session_id,
                        label="SAS ODA user job",
                        progress_callback=lambda payload: send_framed_json(conn, payload),
                    )
                    if not submit_result_has_visible_content(res):
                        alive, probe_detail = probe_session_after_empty_submit(sess)
                        if not alive:
                            raise RuntimeError("SAS submit returned empty output and the SAS session was no longer usable afterwards.\n" + probe_detail)
                    return res
                # Never resubmit user SAS code implicitly after the ODA process
                # dies.  A WORK-space exhaustion can terminate the process, and
                # replaying the same code wastes time and normally fails again.
                # The caller preserves/classifies the SAS log and decides whether
                # a genuinely retryable submission should be started.
                res = with_retry(session_id, _submit, retry_session_loss=False)
                log = str(res.get('LOG',''))
                lst = str(res.get('LST',''))
                if macro_log and macro_warning:
                    log = "=== SAS ODA Macro Bootstrap Log ===\n" + str(macro_log) + "\n=== End SAS ODA Macro Bootstrap Log ===\n\n" + log
                resp = {'status':'ok','log':log,'lst':lst,'macro_bootstrap_meta':macro_meta}
            except Exception as e:
                # try to include recent server-side debug log tail for better diagnostics
                tail = ''
                try:
                    with open(LOG_PATH, 'r', encoding='utf-8') as fh:
                        content = fh.read()
                        if content:
                            lines = content.splitlines()
                            tail = '\n'.join(lines[-300:])
                except Exception:
                    tail = ''
                resp = {'status':'error','error':str(e), 'server_log_tail': tail}
                log_event(f"submit error session_id={session_id} err={e}")
        elif cmd == 'bulk_transfer':
            try:
                from sas_archive_transfer import transfer_many
                sess=ensure_session(session_id)
                payload=req.get('payload',{})
                progress=None
                if payload.get('transfer_progress') and next(iter_saspy_cfg_names()).lower()=='oda':
                    progress=lambda event: send_framed_json(conn,event)
                value=transfer_many(sess,payload,session_home(sess),lambda p:run_fileinfo(sess,p),progress=progress)
                resp={'status':'ok','value':value}
            except Exception as e:
                resp={'status':'error','error':str(e)}
        elif cmd == 'upload':
            local_path = req.get('local_path', '')
            progress_label = req.get('progress_label') or ''
            skip_if_same = req.get('skip_if_same', True)
            try:
                def _upload(sess):
                    log_event(f"upload start session_id={session_id} local_path={local_path} progress_label={progress_label} skip_if_same={skip_if_same}")
                    home = session_home(sess)
                    remote_name = os.path.basename(local_path.replace('\\', '/'))
                    remote_path = f"{home}/{remote_name}"
                    local_size = os.path.getsize(local_path)
                    display_label = progress_label or f"upload: {remote_name}"
                    progress_line_label = f"Upload progress [{display_label}]"
                    if skip_if_same:
                        try:
                            existing_info = run_fileinfo(sess, remote_path)
                        except Exception:
                            existing_info = None
                        if _remote_file_matches_local_upload(existing_info, local_path):
                            print(
                                f"Upload step [{session_id}]: {display_label} -> {remote_path} already matches local size/timestamp; skipping upload.",
                                flush=True,
                            )
                            log_event(f"upload skipped session_id={session_id} remote_path={remote_path} reason=matched_size_timestamp")
                            return remote_path
                    print(f"Upload step [{session_id}]: {display_label} -> {remote_path} ({local_size:,} bytes)", flush=True)
                    def _upload_once(source_path):
                        stop_event = threading.Event()
                        poller = None
                        try:
                            if local_size >= 10 * 1024 * 1024:
                                print_upload_progress(progress_line_label, 0, local_size, done=False)
                                poller = threading.Thread(
                                    target=poll_remote_upload_progress,
                                    args=(session_id, remote_path, local_size, stop_event, progress_line_label),
                                    daemon=True,
                                )
                                poller.start()
                            sess.upload(source_path, remote_path)
                        finally:
                            stop_event.set()
                            if poller is not None:
                                poller.join(timeout=5)
                    _upload_once(local_path)
                    try:
                        info = run_fileinfo(sess, remote_path)
                    except Exception:
                        info = None
                    if not _remote_upload_size_ok(info, local_size):
                        staged_path = None
                        try:
                            staged_path = _stage_upload_source(local_path, remote_name)
                            print(
                                f"Upload verification retry [{session_id}]: {display_label} remote size mismatch after initial upload; retrying from staged temp copy.",
                                flush=True,
                            )
                            _upload_once(staged_path)
                            info = run_fileinfo(sess, remote_path)
                        finally:
                            if staged_path and os.path.exists(staged_path):
                                try:
                                    os.unlink(staged_path)
                                except Exception:
                                    pass
                    if not _remote_upload_size_ok(info, local_size):
                        got_size = info.get('size') if isinstance(info, dict) else None
                        raise IOError(f"Uploaded remote file size mismatch for {remote_path}: expected {local_size} bytes, got {got_size}")
                    final_size = info.get('size') if isinstance(info, dict) else local_size
                    if local_size >= 10 * 1024 * 1024:
                        print_upload_progress(progress_line_label, final_size, local_size, done=True)
                    else:
                        print(
                            f"Upload step [{session_id}]: completed {display_label} -> {remote_path} ({final_size:,} bytes)",
                            flush=True,
                        )
                    log_event(f"upload done session_id={session_id} remote_path={remote_path}")
                    return remote_path
                remote_path = with_retry(session_id, _upload)
                resp = {'status':'ok','remote_path':remote_path}
            except Exception as e:
                resp = {'status':'error','error':str(e)}
                log_event(f"upload error session_id={session_id} local_path={local_path} err={e}")
        elif cmd == 'download':
            requested_remote_path = str(req.get('remote_path', '') or '')
            local_path = req.get('local_path', '')
            try:
                def _download(sess):
                    log_event(f"download start session_id={session_id} remote_path={requested_remote_path} local_path={local_path}")
                    out_path = local_path or os.path.basename(requested_remote_path)
                    out_path = os.path.abspath(out_path)
                    out_dir = os.path.dirname(out_path)
                    if out_dir and not os.path.exists(out_dir):
                        os.makedirs(out_dir, exist_ok=True)
                    remote_info = run_fileinfo(sess, requested_remote_path)
                    if not isinstance(remote_info, dict) or not remote_info.get('exists'):
                        raise FileNotFoundError(f"Remote file does not exist in SAS ODA: {requested_remote_path}")
                    resolved_remote_path = remote_info.get('path') or requested_remote_path
                    remote_size = remote_info.get('size') or 0
                    print(
                        f"Download step [{session_id}]: {resolved_remote_path} -> {out_path} ({remote_size:,} bytes)",
                        flush=True,
                    )
                    stop_event = threading.Event()
                    poller = None
                    try:
                        if remote_size >= 10 * 1024 * 1024:
                            print_upload_progress(f"Download progress [{session_id}]", 0, remote_size, done=False)
                            poller = threading.Thread(
                                target=poll_local_file_progress,
                                args=(out_path, remote_size, stop_event, f"Download progress [{session_id}]"),
                                daemon=True,
                            )
                            poller.start()
                        sess.download(out_path, resolved_remote_path)
                    finally:
                        stop_event.set()
                        if poller is not None:
                            poller.join(timeout=5)
                    if not os.path.exists(out_path):
                        raise FileNotFoundError(f"Download returned without creating local file: {out_path}")
                    final_size = os.path.getsize(out_path)
                    if remote_size > 0 and final_size <= 0:
                        raise IOError(f"Downloaded local file is empty despite non-empty remote file: {out_path}")
                    if remote_size >= 10 * 1024 * 1024:
                        print_upload_progress(f"Download progress [{session_id}]", final_size, remote_size, done=True)
                    else:
                        print(
                            f"Download step [{session_id}]: saved {out_path} ({final_size:,} bytes)",
                            flush=True,
                        )
                    log_event(f"download done session_id={session_id} local_path={out_path}")
                    return out_path
                saved_path = with_retry(session_id, _download)
                resp = {'status':'ok','local_path':saved_path}
            except Exception as e:
                resp = {'status':'error','error':str(e)}
                log_event(f"download error session_id={session_id} remote_path={requested_remote_path} err={e}")
        elif cmd == 'delete':
            remote_file = req.get('remote_file', '')
            remote_dir = req.get('remote_dir', '')
            try:
                log_event(f"delete start session_id={session_id} remote_file={remote_file} remote_dir={remote_dir}")
                with_retry(session_id, lambda sess: run_delete(sess, remote_file, remote_dir))
                resp = {'status':'ok','msg':f'delete attempted for {remote_file}'}
                log_event(f"delete done session_id={session_id} remote_file={remote_file}")
            except Exception as e:
                resp = {'status':'error','error':str(e)}
                log_event(f"delete error session_id={session_id} remote_file={remote_file} err={e}")
        elif cmd == 'dirlist':
            remote_path = req.get('remote_path', '')
            try:
                log_event(f"dirlist start session_id={session_id} remote_path={remote_path}")
                files = with_retry(session_id, lambda sess: sess.dirlist(resolve_remote_path(remote_path, sess)))
                resp = {'status':'ok','files':files}
            except Exception as e:
                resp = {'status':'error','error':str(e)}
                log_event(f"dirlist error session_id={session_id} remote_path={remote_path} err={e}")
        elif cmd == 'fileinfo':
            remote_path = req.get('remote_path', '')
            try:
                log_event(f"fileinfo start session_id={session_id} remote_path={remote_path}")
                info = with_retry(session_id, lambda sess: run_fileinfo(sess, remote_path))
                resp = {'status':'ok','info':info}
            except Exception as e:
                resp = {'status':'error','error':str(e)}
                log_event(f"fileinfo error session_id={session_id} remote_path={remote_path} err={e}")
        elif cmd == 'gethome':
            try:
                log_event(f"gethome start session_id={session_id}")
                home = with_retry(session_id, session_home)
                cfg = getattr(getattr(sessions.get(session_id), '_io', None), 'sascfg', None)
                local = cfg is not None and not (getattr(cfg, 'iomhost', None) or getattr(cfg, 'ssh', None))
                resp = {'status':'ok','home':home,'local':bool(local)}
            except Exception as e:
                resp = {'status':'error','error':str(e)}
                log_event(f"gethome error session_id={session_id} err={e}")
            else:
                log_event(f"gethome done session_id={session_id} home={home}")
        else:
            resp = {'status':'error','error':'unknown command'}
            log_event(f"unknown command session_id={session_id} cmd={cmd}")
        send_framed_json(conn, resp)
        log_event(f"response status={resp.get('status')} cmd={cmd} session_id={session_id}")
    except Exception as e:
        log_event(f"handle_client fatal err={e}")
        try:
            send_framed_json(conn, {'status':'error','error':str(e)})
        except Exception:
            pass
    finally:
        conn.close()
def server_loop():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        s.bind((HOST, PORT))
        s.listen()
        print(f"SAS ODA session server listening on {HOST}:{PORT}", flush=True)
        log_event(f"server_loop listening host={HOST} port={PORT}")
        while True:
            conn, addr = s.accept()
            t = threading.Thread(target=handle_client, args=(conn, addr), daemon=True)
            t.start()
if __name__ == '__main__':
    server_loop()
END_SERVER_PY
$SERVER_PY =~ s/^def handle_client/SAS_Local_Home::python_setup() . SAS_Submit::python_setup() . SAS_Java_Help::python_startup_diagnostics() . 'def handle_client'/me;

sub _session_server_source { return $SERVER_PY; }

sub _server_reachable {
    my ($host, $port) = @_;
    my $sock = IO::Socket::INET->new(
        PeerAddr => $host,
        PeerPort => $port,
        Proto    => 'tcp',
        Timeout  => ($SERVER_CONNECT_TIMEOUT_SECONDS > 0 ? $SERVER_CONNECT_TIMEOUT_SECONDS : 1),
    );
    # Some macOS Perl/socket combinations return an object after a failed
    # connect. A socket object alone does not establish a TCP connection.
    return ($sock && defined(getpeername($sock))) ? 1 : 0;
}

sub _wait_for_server_port_state {
    my ($want_up, $timeout_seconds) = @_;
    my $deadline = time() + (($timeout_seconds && $timeout_seconds > 0) ? $timeout_seconds : 1);
    while (time() <= $deadline) {
        my $up = _server_reachable($SERVER_HOST, $SERVER_PORT) ? 1 : 0;
        return 1 if ($want_up && $up) || (!$want_up && !$up);
        sleep 1;
    }
    return 0;
}

sub _session_server_error_is_transport {
    my ($resp) = @_;
    return 0 unless $resp && ref($resp) eq 'HASH';
    my $error = $resp->{error};
    return 0 unless defined $error && length $error;
    return ($error =~ /(cannot connect to session server|failed to send request to session server|timed out waiting for session server response|timed out after \d+s|failed to read response header from session server|failed to read response body from session server|incomplete response header|incomplete response body|Broken pipe|No SAS process attached|SAS process has terminated unexpectedly)/i) ? 1 : 0;
}

sub _session_server_progress_is_macro_bootstrap {
    my ($progress) = @_;
    return 0 unless $progress && ref($progress) eq 'HASH';
    return 0 unless ($progress->{status} // '') eq 'progress';

    my $kind = $progress->{kind} // '';
    return 1 if $kind eq 'macro_bootstrap_started';
    return 1 if $kind eq 'submit_heartbeat' && (($progress->{label} // '') =~ /macro bootstrap/i);
    return 0;
}
sub _restart_session_server {
    my ($self) = @_;
    $self->{_session_server_ready} = 0 if ref $self;
    my $shutdown = _call_session_server({ cmd => 'shutdown' }, $SERVER_CONNECT_TIMEOUT_SECONDS);
    if (!$shutdown || ($shutdown->{status} // '') ne 'ok') {
        warn "Warning: could not gracefully stop the SAS ODA session server before restart; waiting for the port to clear.\n";
    }
    _wait_for_server_port_state(0, 5);
    $self->_start_server_if_needed();
}

sub _repo_python_env_for_session_server {
    my $module_file = abs_path(__FILE__) || File::Spec->rel2abs(__FILE__);
    $module_file =~ s{\\}{/}g;
    my $module_dir = dirname($module_file);
    my $repo_root = dirname($module_dir);
    my $venv_dir = File::Spec->catdir($repo_root, '.venv-pipeline');
    my $python_bin = $ENV{PIPELINE_PYTHON_BIN} || '';
    my @python_candidates = (
        File::Spec->catfile($venv_dir, 'bin', 'python'),
        File::Spec->catfile($venv_dir, 'bin', 'python3'),
    );
    if (!length($python_bin) && -f File::Spec->catfile($venv_dir, '.python-bin')) {
        if (open(my $py_fh, '<', File::Spec->catfile($venv_dir, '.python-bin'))) {
            $python_bin = <$py_fh> // '';
            $python_bin =~ s/[\r\n]+\z//;
            close $py_fh;
        }
    }
    for my $candidate (@python_candidates) {
        if (!length($python_bin) && -x $candidate) {
            $python_bin = $candidate;
            last;
        }
    }
    $python_bin = 'python3' unless length $python_bin;

    my @site_candidates = (
        File::Spec->catdir($venv_dir, 'Lib', 'site-packages'),
        glob(File::Spec->catdir($venv_dir, 'lib', 'python*', 'site-packages')),
        File::Spec->catdir($venv_dir, 'lib', 'site-packages'),
    );
    my $site_packages = '';
    for my $candidate (@site_candidates) {
        if (-d $candidate) {
            $site_packages = $candidate;
            last;
        }
    }
    return ($python_bin, $site_packages);
}

sub _prewarm_session_server {
    my ($self) = @_;
    return 1 unless $self->{persistent} && $self->{session_id};
    return 1 if exists $ENV{SAS_ODA_SESSION_PREWARM} && !_runner_env_truthy($ENV{SAS_ODA_SESSION_PREWARM});
    $self->{_prewarm_create_msg} = '';

    my $payload = {
        cmd        => 'create',
        session_id => $self->{session_id},
    };
    my $resp = _call_session_server($payload, $SERVER_CREATE_TIMEOUT_SECONDS);
    if (_session_server_error_is_transport($resp) && !$self->{_prewarm_restart_in_progress}) {
        warn "Warning: SAS ODA session prewarm hit a transport/timeout failure; restarting the local SAS ODA session server and retrying once.\n";
        local $self->{_prewarm_restart_in_progress} = 1;
        $self->_restart_session_server();
        $resp = _call_session_server($payload, $SERVER_CREATE_TIMEOUT_SECONDS);
    }

    if ($resp && ($resp->{status} // '') eq 'ok') {
        my $msg = $resp->{msg} // '';
        $self->{_prewarm_create_msg} = $msg;
        my $elapsed = defined $resp->{create_elapsed_seconds} ? $resp->{create_elapsed_seconds} : undef;
        if (defined $elapsed && length $elapsed) {
            print STDERR "SAS ODA persistent session prewarmed for $self->{session_id} in ${elapsed}s.\n";
        } elsif ($msg eq 'exists') {
            print STDERR "SAS ODA persistent session already warm for $self->{session_id}.\n" if _runner_env_truthy($ENV{SAS_ODA_PREWARM_VERBOSE});
        }
        return 1;
    }

    warn "Warning: SAS ODA session server is reachable, but SAS session prewarm failed for $self->{session_id}: "
       . (($resp && $resp->{error}) ? $resp->{error} : 'unknown error') . "\n";
    $self->{_prewarm_create_msg} = '';
    return 0;
}

sub _call_persistent_session_server {
    my ($self, $payload, $timeout_seconds, $label) = @_;
    $self->_start_server_if_needed();
    my $resp = _call_session_server($payload, $timeout_seconds);
    if ($resp && ($resp->{status} // '') eq 'ok') {
        $self->{_session_server_ready} = 1;
        return $resp;
    }

    if (_session_server_error_is_transport($resp)) {
        warn "Warning: restarting persistent SAS ODA session server after $label transport failure.\n";
        $self->_restart_session_server();
        $resp = _call_session_server($payload, $timeout_seconds);
        $self->{_session_server_ready} = 1 if $resp && ($resp->{status} // '') eq 'ok';
    }

    return $resp;
}

sub _existing_helper_update_notice {
    my ($ping) = @_;
    return '' if length($ping->{runtime_revision} // '');
    return "The existing SAS helper on port $SERVER_PORT predates the current performance fixes. "
      . "Its WORK sessions are being preserved. Use a fresh helper on an unused port to apply all fixes; "
      . "save needed WORK tables before deliberately closing the old helper.\n";
}

sub _start_server_if_needed {
    my ($self) = @_;
    return unless $self->{persistent} && $self->{session_id};
    $self->{_prewarm_create_msg} = '';
    if ($self->{_session_server_ready}) {
        return if _server_reachable($SERVER_HOST, $SERVER_PORT);
        $self->{_session_server_ready} = 0;
    }
    # If a server is already reachable, make sure it speaks the current
    # protocol/version so file-only operations do not get stuck on an older
    # eager-macro-loading implementation.
    if (_server_reachable($SERVER_HOST, $SERVER_PORT)) {
        my $ping = _call_session_server({ cmd => 'ping' }, $SERVER_CONNECT_TIMEOUT_SECONDS);
        if ($ping && ($ping->{status} // '') eq 'ok' && ($ping->{server_api_version} // '') eq $SERVER_API_VERSION) {
            my $notice = _existing_helper_update_notice($ping);
            warn $notice if length $notice;
            $self->{_session_server_ready} = 1;
            $self->_prewarm_session_server();
            return;
        }
        if ($ping && ($ping->{status} // '') eq 'ok' && length($ping->{server_api_version} // '')) {
            warn "Warning: restarting stale or incompatible SAS ODA session server on $SERVER_HOST:$SERVER_PORT\n";
            my $shutdown = _call_session_server({ cmd => 'shutdown' }, $SERVER_CONNECT_TIMEOUT_SECONDS);
            if (!$shutdown || ($shutdown->{status} // '') ne 'ok') {
                warn "Warning: could not gracefully stop the stale SAS ODA session server; continuing to wait for the port to clear.\n";
            }
            _wait_for_server_port_state(0, 5);
        } else {
            warn "Warning: SAS ODA session server ping was inconclusive on $SERVER_HOST:$SERVER_PORT; reusing the existing reachable server without forcing a restart.\n";
            $self->{_session_server_ready} = 1;
            $self->_prewarm_session_server();
            return;
        }
    }
    # Refresh the helper script on disk when the embedded server changes so
    # future restarts cannot accidentally relaunch stale Python code.
    my $module_file = abs_path(__FILE__) || File::Spec->rel2abs(__FILE__);
    $module_file =~ s{\\}{/}g;
    my $dir = dirname($module_file);
    my $server_path = File::Spec->catfile($dir, 'sas_oda_session_server.py');
    my $should_write_server = 1;
    if (-e $server_path && open(my $existing_fh, '<', $server_path)) {
        local $/;
        my $existing = <$existing_fh>;
        close $existing_fh;
        $should_write_server = (!defined($existing) || $existing ne $SERVER_PY) ? 1 : 0;
    }
    if ($should_write_server) {
        open my $fh, '>', $server_path or warn "Could not write server file: $server_path: $!" and return;
        print $fh $SERVER_PY;
        close $fh;
        chmod 0755, $server_path;
    }
    # start server in background
    my ($python_bin, $site_packages) = _repo_python_env_for_session_server();
    my $server_path_for_python = _normalize_local_path_for_python($server_path, $python_bin);
    my $server_stdio_mode = $ENV{SAS_ODA_SERVER_STDIO} // '';
    my $inherit_server_stdio =
      $server_stdio_mode =~ /^(?:1|true|yes|on|inherit|show)$/i ? 1 :
      $server_stdio_mode =~ /^(?:0|false|no|off|silent|hide)$/i ? 0 :
      ((-t STDOUT || -t STDERR) ? 1 : 0);
    my $pid = fork();
    if (!defined $pid) {
        warn "Could not fork SAS ODA session server launcher: $!\n";
        return;
    }
    if ($pid == 0) {
        # A persistent service outlives the CLI's owned scratch directory.
        if (length($ENV{MCP4SAS_SESSION_TEMP_DIR} // '')) {
            $ENV{TMPDIR} = _normalize_local_path_for_python($ENV{MCP4SAS_SESSION_TEMP_DIR}, $python_bin);
        } else {
            delete $ENV{TMPDIR} if length($ENV{MCP4SAS_WORKER_TEMP_DIR} // '');
        }
        delete $ENV{MCP4SAS_WORKER_TEMP_DIR};
        if (defined($site_packages) && length($site_packages) && -d $site_packages) {
            $ENV{PYTHONPATH} = length($ENV{PYTHONPATH} // '')
              ? "$site_packages:$ENV{PYTHONPATH}"
              : $site_packages;
        }
        $ENV{PIPELINE_PYTHON_BIN} = $python_bin if length $python_bin;
        open STDIN,  '<', File::Spec->devnull();
        unless ($inherit_server_stdio) {
            open STDOUT, '>', File::Spec->devnull();
            open STDERR, '>', File::Spec->devnull();
        }
        exec { $python_bin } $python_bin, $server_path_for_python;
        exit 127;
    }
    # wait a short time for server to start
    if (_wait_for_server_port_state(1, 10)) {
        my $ping = _call_session_server({ cmd => 'ping' }, $SERVER_CONNECT_TIMEOUT_SECONDS);
        if ($ping && ($ping->{status} // '') eq 'ok' && ($ping->{server_api_version} // '') eq $SERVER_API_VERSION) {
            $self->{_session_server_ready} = 1;
            $self->_prewarm_session_server();
            return;
        }
    }
    # Slow hosts can miss this initial startup probe even though the helper
    # comes up moments later. Let the first real request decide whether the
    # startup actually failed so we avoid a misleading warning.
    $self->{_session_server_ready} = 0;
    return;
}

sub _recv_exact_with_timeout {
    my ($sock, $length, $timeout_seconds, $label) = @_;
    my $select = IO::Select->new($sock);
    my $data = '';
    my $started = time();
    my $deadline = ($timeout_seconds && $timeout_seconds > 0) ? time() + $timeout_seconds : 0;
    my $heartbeat_seconds = int($ENV{SAS_ODA_CLIENT_HEARTBEAT_SECONDS} // 20);
    my $last_heartbeat = time();

    while (length($data) < $length) {
        my $wait_seconds;
        if ($deadline) {
            $wait_seconds = $deadline - time();
            return (undef, "timed out waiting for session server response while reading $label")
              if $wait_seconds <= 0;
        }
        my $poll_seconds = defined($wait_seconds)
          ? (($heartbeat_seconds > 0 && $wait_seconds > $heartbeat_seconds) ? $heartbeat_seconds : $wait_seconds)
          : (($heartbeat_seconds > 0) ? $heartbeat_seconds : undef);
        my @ready = defined($poll_seconds) ? $select->can_read($poll_seconds) : $select->can_read();
        unless (@ready) {
            return (undef, "timed out waiting for session server response while reading $label")
              if $deadline && time() >= $deadline;
            if ($heartbeat_seconds > 0 && time() - $last_heartbeat >= $heartbeat_seconds) {
                my $elapsed = int(time() - $started);
                my $timeout_note = $deadline
                  ? sprintf(", timeout=%ds", int($timeout_seconds || 0))
                  : ", timeout=disabled";
                warn "Waiting for SAS ODA session server response while reading $label (elapsed=${elapsed}s$timeout_note)...\n";
                $last_heartbeat = time();
            }
            next;
        }

        my $chunk = '';
        my $got = $sock->recv($chunk, $length - length($data));
        return (undef, "failed to read $label from session server")
          unless defined $got;
        last if $chunk eq '';
        $data .= $chunk;
    }

    return ($data, undef);
}

sub _read_session_server_frame {
    my ($sock, $timeout_seconds) = @_;
    my ($rhdr, $read_hdr_error) = _recv_exact_with_timeout($sock, 8, $timeout_seconds, 'response header');
    return (undef, $read_hdr_error) if $read_hdr_error;
    if (length($rhdr) != 8) {
        return (
            undef,
            {
                status => 'error',
                error  => 'session server returned an incomplete response header',
                raw    => $rhdr,
            }
        );
    }

    my $rlen = unpack('Q>', $rhdr);
    my ($data, $read_body_error) = _recv_exact_with_timeout($sock, $rlen, $timeout_seconds, 'response body');
    return (undef, { status => 'error', error => $read_body_error }) if $read_body_error;
    if (length($data) != $rlen) {
        return (
            undef,
            {
                status => 'error',
                error  => 'session server returned an incomplete response body',
                raw    => $data,
            }
        );
    }

    my $resp;
    eval { $resp = decode_json($data); };
    if ($@) {
        return (undef, { status => 'error', error => "JSON parse error: $@", raw => $data });
    }
    return ($resp, undef);
}

sub _call_session_server {
    my ($payload, $timeout_seconds) = @_;
    $payload = { %{$payload}, local_home => $ENV{SAS_LOCAL_HOME_DIR} // '' }
      if $payload->{session_id};
    # File transfers cross the same Perl/Python path boundary as startup.
    if (exists($payload->{local_path}) || ref($payload->{payload}) eq 'HASH' || ref($payload->{uploads}) eq 'ARRAY' || ref($payload->{downloads}) eq 'ARRAY') {
        my ($python_bin) = _repo_python_env_for_session_server();
        $payload = _normalize_python_action_args($payload, $python_bin);
    }
    my $json = encode_json($payload);
    my $sock = IO::Socket::INET->new(
        PeerAddr => $SERVER_HOST,
        PeerPort => $SERVER_PORT,
        Proto    => 'tcp',
        Timeout  => ($SERVER_CONNECT_TIMEOUT_SECONDS > 0 ? $SERVER_CONNECT_TIMEOUT_SECONDS : 5),
    );
    return { status => 'error', error => 'cannot connect to session server' }
      unless $sock && defined(getpeername($sock));
    $sock->autoflush(1);
    # send length-prefixed
    my $len = length($json);
    my $hdr = pack('Q>', $len);
    my $payload_bytes = $hdr . $json;
    my $sent = 0;
    while ($sent < length($payload_bytes)) {
        # Write directly to the connected stream; IO::Socket::send can croak
        # while looking up a peer if the connection closes between checks.
        local $SIG{PIPE} = 'IGNORE';
        my $written = syswrite($sock, $payload_bytes, length($payload_bytes) - $sent, $sent);
        if (!defined $written || $written <= 0) {
            close $sock;
            return { status => 'error', error => 'failed to send request to session server' };
        }
        $sent += $written;
    }
    shutdown($sock, 1);

    my $resp;
    my $last_progress;
    while (1) {
        my ($frame, $frame_error) = _read_session_server_frame($sock, $timeout_seconds);
        if ($frame_error) {
            close $sock;
            my $error_resp = ref($frame_error) eq 'HASH'
              ? $frame_error
              : { status => 'error', error => $frame_error };
            $error_resp->{last_progress} = $last_progress if $last_progress;
            return $error_resp;
        }
        $resp = $frame;
        if (ref($resp) eq 'HASH' && ($resp->{status} // '') eq 'progress') {
            if (($resp->{kind} // '') eq 'transfer' && ($payload->{cmd} // '') eq 'bulk_transfer') {
                _display_download_progress($resp);
            }
            $last_progress = $resp;
            next;
        }
        last;
    }
    close $sock;
    $resp->{last_progress} = $last_progress if ref($resp) eq 'HASH' && $last_progress && !exists $resp->{last_progress};
    return SAS_Java_Help::decorate_result($resp);
}

my %_python_windows_path_cache;
sub _python_uses_windows_paths {
    my ($python_bin) = @_;
    $python_bin ||= $ENV{PIPELINE_PYTHON_BIN} || '';
    return $^O eq 'MSWin32' unless length $python_bin;
    return $_python_windows_path_cache{$python_bin}
      if exists $_python_windows_path_cache{$python_bin};
    open my $probe, '-|', $python_bin, '-c', 'import os; print(os.name)'
      or die "Cannot inspect Python path convention for $python_bin: $!\n";
    my $name = <$probe> // '';
    close $probe or die "Python path-convention probe failed for $python_bin\n";
    $name =~ s/\s+\z//;
    die "Unknown Python path convention '$name' for $python_bin\n" unless $name eq 'nt' || $name eq 'posix';
    return $_python_windows_path_cache{$python_bin} = ($name eq 'nt' ? 1 : 0);
}

sub _normalize_local_path_for_python {
    my ($path, $python_bin) = @_;
    return $path unless defined $path && length $path;
    if (_python_uses_windows_paths($python_bin)) {
        return $path if $path =~ m{^[A-Za-z]:[\\/]} || $path =~ m{^\\\\};
        if ($^O eq 'cygwin' && $path =~ m{^/}) {
            # A Windows-launched Cygwin Perl can inherit another Cygwin's
            # cygpath (or Git's restricted variant) through PATH. Use the
            # converter belonging to this interpreter and its mount table.
            my $cygpath=File::Spec->catfile(File::Basename::dirname($^X),'cygpath.exe');
            $cygpath='cygpath' unless -x $cygpath;
            open my $convert, '-|', $cygpath, '-am', $path
              or die "Cannot convert path for Windows Python: $!\n";
            my $converted = <$convert> // '';
            close $convert or die "cygpath failed for $path\n";
            $converted =~ s/[\r\n]+\z//;
            die "Empty Windows path for $path\n" unless length $converted;
            return $converted;
        }
        if ($path =~ m{^/(?:mnt|cygdrive)/([A-Za-z])(?:/(.*))?$}) {
            return uc($1) . ':/' . ($2 // '');
        }
        return $path;
    }
    # Cygwin getcwd() may yield E:/... even though the helper Python is the
    # POSIX /usr/bin/python. Linux Python treats E:/... as relative and
    # prepends cwd, so convert it to the project's /mnt/<drive>/ convention.
    if ($^O eq 'cygwin' && $path =~ m{^([A-Za-z]):[\\/](.*)$}) {
        my ($drive, $rest) = (lc($1), $2 // '');
        $rest =~ s{\\}{/}g;
        return "/mnt/$drive/$rest";
    }
    return $path if $path =~ m{^[A-Za-z]:[\\/]} || $path =~ m{^\\\\};
    return $path if $^O eq 'cygwin' && $path =~ m{^/mnt/[A-Za-z](?:/|$)};
    if ($path =~ m{^/mnt/([A-Za-z])(?:/(.*))?$}) {
        my ($drive, $rest) = (uc($1), $2 // '');
        return length($rest) ? "${drive}:/$rest" : "${drive}:/";
    }
    if ($path =~ m{^/([A-Za-z])/(.*)$}) {
        my ($drive, $rest) = (uc($1), $2);
        return "${drive}:/$rest";
    }
    return $path;
}

sub _normalize_python_action_args {
    my ($args_ref, $python_bin) = @_;
    $args_ref = {} unless ref($args_ref) eq 'HASH';
    my %normalized = %{$args_ref};
    for my $key (qw(local_path download_local_path code_path result_path args_path json_path py_path)) {
        next unless exists $normalized{$key};
        $normalized{$key} = _normalize_local_path_for_python($normalized{$key}, $python_bin);
    }
    for my $list_key (qw(uploads downloads)) {
        next unless ref($normalized{$list_key}) eq 'ARRAY';
        $normalized{$list_key} = [ map {
            my %item = ref($_) eq 'HASH' ? %{$_} : ();
            $item{local_path} = _normalize_local_path_for_python($item{local_path}, $python_bin)
              if exists $item{local_path};
            \%item;
        } @{ $normalized{$list_key} } ];
    }
    if (ref($normalized{payload}) eq 'HASH') {
        $normalized{payload} = _normalize_python_action_args($normalized{payload}, $python_bin);
    }
    return \%normalized;
}

sub _report_one_shot_connection_lifecycle {
    my ($result, $default_action) = @_;
    return unless ref($result) eq 'HASH' && ref($result->{connection_lifecycle}) eq 'HASH';
    my $life = $result->{connection_lifecycle};
    print "Pipeline SAS connection lifecycle:\n";
    print "  subprocess id: " . ($life->{subprocess_id} // 'unknown') . "\n";
    print "  mode: " . ($life->{mode} // 'one-shot') . "\n";
    print "  action: " . ($life->{action} // $default_action) . "\n";
    print "  result: " . ($life->{result} // 'unknown') . "\n";
    print "  closure reason: " . ($life->{closure_reason} // 'one-shot action completed') . "\n";
    print "  shutdown outcome: $life->{shutdown_outcome}\n"
        if defined($life->{shutdown_outcome}) && length($life->{shutdown_outcome});
    print "  SAS log: $life->{sas_log_summary}\n"
        if defined($life->{sas_log_summary}) && length($life->{sas_log_summary});
    print "  next step: $life->{next_step}\n"
        if defined($life->{next_step}) && length($life->{next_step});
}

sub _run_nonpersistent_sas_logic_via_python {
    my ($sas_code) = @_;

    my ($codefh, $code_path) = tempfile('sas_inline_code_XXXX', SUFFIX => '.sas', UNLINK => 0, DIR => _runner_temp_dir());
    print {$codefh} ($sas_code // '');
    close $codefh;

    my ($jsonfh, $json_path) = tempfile('sas_inline_result_XXXX', SUFFIX => '.json', UNLINK => 0, DIR => _runner_temp_dir());
    close $jsonfh;

    my ($pyfh, $py_path) = tempfile('sas_inline_runner_XXXX', SUFFIX => '.py', UNLINK => 0, DIR => _runner_temp_dir());
    print {$pyfh} $INLINE_PYTHON_SOURCE;
    print {$pyfh} <<'END_NONPERSISTENT_PY';

def _export_macro_bootstrap_meta(session_obj):
    if session_obj is None:
        return {}
    return {
        'started_at': getattr(session_obj, '_macro_bootstrap_started_at', '') or '',
        'finished_at': getattr(session_obj, '_macro_bootstrap_finished_at', '') or '',
        'elapsed_seconds': getattr(session_obj, '_macro_bootstrap_elapsed_seconds', ''),
        'ok': getattr(session_obj, '_macro_bootstrap_ok', '') or '',
        'debug_macro_exists': getattr(session_obj, '_debug_macro_exists', '') or '',
        'skipped': getattr(session_obj, '_macro_bootstrap_skipped', '') or '',
        'warning': bool(getattr(session_obj, '_macro_bootstrap_warning', False)),
        'log_path': getattr(session_obj, '_macro_bootstrap_log_path', '') or '',
    }

def _endsas_safely(session_obj, action, result, next_step=''):
    try:
        sess = getattr(session_obj, '_session', None)
        if sess is not None:
            sess.endsas()
            return 'SASPy endsas() returned without exception'
        return 'no session object was available for SASPy endsas()'
    except Exception as exc:
        sys.stderr.write(f'WARNING: SAS connection cleanup raised {type(exc).__name__}: {exc}\n')
        sys.stderr.flush()
        return f'SASPy endsas() raised {type(exc).__name__}: {exc}'

if __name__ == '__main__':
    code_path = sys.argv[1]
    result_path = sys.argv[2]
    payload = {
        'status': 'error',
        'error': '',
        'log': '',
        'lst': '',
        'macro_bootstrap_meta': {},
    }
    session_obj = None
    try:
        with open(code_path, 'r', encoding='utf-8') as fh:
            sas_code = fh.read()
        res = run_sas_logic(sas_code, session_obj)
        if isinstance(res, (list, tuple)) and len(res) >= 3:
            session_obj = res[2]
        payload['macro_bootstrap_meta'] = _export_macro_bootstrap_meta(session_obj)
        if isinstance(res, (list, tuple)) and len(res) >= 2 and res[0] != "ERROR":
            payload['status'] = 'ok'
            payload['log'] = str(res[0] or '')
            payload['lst'] = str(res[1] or '')
        else:
            payload['error'] = str(res[1] if isinstance(res, (list, tuple)) and len(res) >= 2 else 'unknown error')
    except BaseException as exc:
        payload['error'] = f"{type(exc).__name__}: {exc}\n{traceback.format_exc()}"
    finally:
        close_result = 'success' if payload.get('status') == 'ok' else 'failure'
        session = getattr(session_obj, '_session', None)
        subprocess_id = _saspy_subprocess_id(session_obj) if session is not None else _LAST_SASPY_SUBPROCESS_ID
        shutdown_outcome = _endsas_safely(
            session_obj,
            'SAS code submission (including macro bootstrap when required)',
            close_result,
            'No further SAS connection is expected for this one-shot run.',
        )
        if subprocess_id != 'unknown':
            sas_log = str(payload.get('log') or '')
            log_errors = sum(1 for line in sas_log.splitlines() if line.lstrip().startswith(('ERROR:', 'ERROR ')))
            log_warnings = sum(1 for line in sas_log.splitlines() if line.lstrip().startswith('WARNING:'))
            lifecycle_result = close_result
            next_step = 'No further SAS connection is expected for this one-shot run.'
            if close_result == 'success' and log_errors:
                lifecycle_result = f'SAS submit returned with {log_errors} ERROR line{"s" if log_errors != 1 else ""} in its log'
                next_step = 'Inspect the saved SAS log; the program reported errors even though the connection closed normally.'
            if session is None:
                closure_reason = 'the helper ended without a session object; this cleanup call could not close the SASPy connection.'
            elif close_result == 'success':
                closure_reason = 'the pipeline intentionally called SASPy endsas() after capturing the one-shot SAS submit response; the connection was no longer needed.'
            else:
                closure_reason = 'the pipeline attempted SASPy endsas() during cleanup after the one-shot SAS submit failed; inspect the saved SAS error and log.'
            payload['connection_lifecycle'] = {
                'subprocess_id': subprocess_id,
                'mode': 'one-shot',
                'action': 'SAS code submission (including macro bootstrap when required)',
                'result': lifecycle_result,
                'closure_reason': closure_reason,
                'shutdown_outcome': shutdown_outcome,
                'sas_log_summary': f'{log_errors} ERROR lines; {log_warnings} WARNING lines; {len(str(payload.get("lst") or ""))} listing characters',
                'next_step': next_step,
            }
        with open(result_path, 'w', encoding='utf-8') as fh:
            json.dump(payload, fh, ensure_ascii=False)
END_NONPERSISTENT_PY
    close $pyfh;

    my ($python_bin, $site_packages) = _repo_python_env_for_session_server();
    my $py_path_for_python   = _normalize_local_path_for_python($py_path, $python_bin);
    my $code_path_for_python = _normalize_local_path_for_python($code_path, $python_bin);
    my $json_path_for_python = _normalize_local_path_for_python($json_path, $python_bin);
    local $ENV{PIPELINE_PYTHON_BIN} = $python_bin if defined($python_bin) && length($python_bin);
    local $ENV{SAS_ODA_STATUS_FILE} = _normalize_local_path_for_python($ENV{SAS_ODA_STATUS_FILE}, $python_bin)
      if length($ENV{SAS_ODA_STATUS_FILE} // '');
    if (defined($site_packages) && length($site_packages) && -d $site_packages) {
        local $ENV{PYTHONPATH} = length($ENV{PYTHONPATH} // '')
          ? "$site_packages:$ENV{PYTHONPATH}"
          : $site_packages;
        system { $python_bin } $python_bin, $py_path_for_python, $code_path_for_python, $json_path_for_python;
    } else {
        system { $python_bin } $python_bin, $py_path_for_python, $code_path_for_python, $json_path_for_python;
    }

    my $exit_code = $? >> 8;
    my $signal = $? & 127;
    my $result = {};
    if (-e $json_path && open(my $rfh, '<', $json_path)) {
        local $/;
        my $json = <$rfh>;
        close $rfh;
        eval { $result = decode_json($json) if defined $json && length $json; };
        if ($@) {
            $result = {
                status => 'error',
                error  => "Could not parse inline SAS Python result JSON: $@",
            };
        }
    } else {
        $result = {
            status => 'error',
            error  => 'Inline SAS Python helper did not produce a result JSON file.',
        };
    }

    unlink $code_path if defined $code_path && -e $code_path;
    unlink $json_path if defined $json_path && -e $json_path;
    unlink $py_path   if defined $py_path   && -e $py_path;

    $result = SAS_Java_Help::decorate_result($result);
    _report_one_shot_connection_lifecycle($result, 'SAS code submission');

    if (($exit_code != 0 || $signal != 0) && (!ref($result) || ($result->{status} // '') ne 'ok')) {
        my $detail = $result->{error} // 'unknown inline SAS Python helper failure';
        $detail .= " (exit=$exit_code, signal=$signal)";
        return {
            status => 'error',
            error  => $detail,
            log    => '',
            lst    => '',
        };
    }

    return $result;
}

sub _run_nonpersistent_python_action {
    my ($action, $args_ref) = @_;
    my ($python_bin, $site_packages) = _repo_python_env_for_session_server();
    $args_ref = _normalize_python_action_args($args_ref, $python_bin);

    my ($argsfh, $args_path) = tempfile('sas_action_args_XXXX', SUFFIX => '.json', UNLINK => 0, DIR => _runner_temp_dir());
    print {$argsfh} encode_json($args_ref);
    close $argsfh;

    my ($jsonfh, $json_path) = tempfile('sas_action_result_XXXX', SUFFIX => '.json', UNLINK => 0, DIR => _runner_temp_dir());
    close $jsonfh;

    my ($pyfh, $py_path) = tempfile('sas_action_runner_XXXX', SUFFIX => '.py', UNLINK => 0, DIR => _runner_temp_dir());
    print {$pyfh} $INLINE_PYTHON_SOURCE;
    print {$pyfh} <<'END_NONPERSISTENT_ACTION_PY';

def _endsas_safely(session_obj, action, result, next_step=''):
    try:
        sess = getattr(session_obj, '_session', None)
        if sess is not None:
            sess.endsas()
            return 'SASPy endsas() returned without exception'
        return 'no session object was available for SASPy endsas()'
    except Exception as exc:
        sys.stderr.write(f'WARNING: SAS connection cleanup raised {type(exc).__name__}: {exc}\n')
        sys.stderr.flush()
        return f'SASPy endsas() raised {type(exc).__name__}: {exc}'

def _action_dispatch(action, payload):
    session_obj = None
    if action == 'bulk_transfer':
        results = {'uploads': [], 'downloads': []}
        uploads = list(payload.get('uploads') or [])
        downloads = list(payload.get('downloads') or [])
        archive_enabled = _archive_transfer_enabled(payload)
        if archive_enabled and (len(uploads) >= 2 or any("'" in os.path.basename(str(item.get('local_path', '')).replace('\\', '/')) for item in uploads)):
            _, session_obj = get_session(session_obj)
            try:
                results['uploads'], session_obj = upload_files_archive(uploads, session_obj)
            except Exception as exc:
                print(f"WARNING: Archive upload failed; falling back to individual transfers: {exc}", flush=True)
                results['uploads'] = []
        if not results['uploads'] and uploads:
            for item in uploads:
                value, session_obj = upload_file(
                    str(item.get('local_path', '') or ''),
                    session_obj,
                    item.get('progress_label'),
                    bool(item.get('skip_if_same', True)),
                )
                if value is None or (isinstance(value, str) and value.startswith('PYTHON ERROR:')):
                    raise RuntimeError(str(value or 'unknown bulk upload failure'))
                results['uploads'].append({'local_path': item.get('local_path', ''), 'remote_path': value})
        if archive_enabled and len(downloads) >= 2:
            _, session_obj = get_session(session_obj)
            try:
                results['downloads'], session_obj = download_files_archive(downloads, session_obj)
            except Exception as exc:
                print(f"WARNING: Archive download failed; falling back to individual transfers: {exc}", flush=True)
                results['downloads'] = []
        if not results['downloads'] and downloads:
            for item in downloads:
                value, session_obj = download_file(
                    str(item.get('remote_path', '') or ''),
                    str(item.get('local_path', '') or ''),
                    session_obj,
                )
                if value is None or (isinstance(value, str) and value.startswith('PYTHON ERROR:')):
                    raise RuntimeError(str(value or 'unknown bulk download failure'))
                results['downloads'].append({'remote_path': item.get('remote_path', ''), 'local_path': value})
        return results, session_obj
    if action == 'fileinfo':
        return remote_file_info(str(payload.get('remote_path', '') or ''), session_obj)
    if action == 'download':
        return download_file(
            str(payload.get('remote_path', '') or ''),
            str(payload.get('local_path', '') or ''),
            session_obj,
        )
    if action == 'upload':
        return upload_file(
            str(payload.get('local_path', '') or ''),
            session_obj,
            payload.get('progress_label'),
            bool(payload.get('skip_if_same', True)),
        )
    if action == 'dirlist':
        return dirlist(str(payload.get('remote_path', '') or ''), session_obj)
    if action == 'delete':
        return delete_file(
            str(payload.get('remote_file', '') or ''),
            str(payload.get('remote_dir', '') or ''),
            session_obj,
        )
    if action == 'bulk_delete':
        return delete_files_bulk(list(payload.get('targets') or []), session_obj)
    if action == 'gethome':
        return get_sas_home(session_obj)
    raise RuntimeError(f"Unsupported nonpersistent action: {action}")

if __name__ == '__main__':
    action = sys.argv[1]
    args_path = sys.argv[2]
    result_path = sys.argv[3]
    payload = {
        'status': 'error',
        'error': '',
        'value': None,
    }
    session_obj = None
    action_args = {}
    try:
        with open(args_path, 'r', encoding='utf-8') as fh:
            action_args = json.load(fh)
        value, session_obj = _action_dispatch(action, action_args)
        if isinstance(value, str) and value.startswith('PYTHON ERROR:'):
            payload['error'] = value
        else:
            payload['status'] = 'ok'
            payload['value'] = value
    except BaseException as exc:
        payload['error'] = f"{type(exc).__name__}: {exc}\n{traceback.format_exc()}"
    finally:
        close_result = 'success' if payload.get('status') == 'ok' else 'failure'
        action_label = str(action_args.get('connection_purpose') or action.replace('_', ' '))
        next_step = str(action_args.get('connection_next_step') or '')
        session = getattr(session_obj, '_session', None)
        subprocess_id = _saspy_subprocess_id(session_obj) if session is not None else _LAST_SASPY_SUBPROCESS_ID
        shutdown_outcome = _endsas_safely(session_obj, action_label, close_result, next_step)
        if subprocess_id != 'unknown':
            if session is None:
                closure_reason = 'the helper ended without a session object; this cleanup call could not close the SASPy connection.'
            elif close_result == 'success':
                closure_reason = 'the pipeline intentionally called SASPy endsas() after the one-shot file action completed; the connection was no longer needed.'
            else:
                closure_reason = 'the pipeline attempted SASPy endsas() during cleanup after the one-shot file action failed; inspect the reported error.'
            payload['connection_lifecycle'] = {
                'subprocess_id': subprocess_id,
                'mode': 'one-shot',
                'action': action_label,
                'result': close_result,
                'closure_reason': closure_reason,
                'shutdown_outcome': shutdown_outcome,
                'next_step': next_step,
            }
        with open(result_path, 'w', encoding='utf-8') as fh:
            json.dump(payload, fh, ensure_ascii=False)
END_NONPERSISTENT_ACTION_PY
    close $pyfh;

    my $py_path_for_python   = _normalize_local_path_for_python($py_path, $python_bin);
    my $args_path_for_python = _normalize_local_path_for_python($args_path, $python_bin);
    my $json_path_for_python = _normalize_local_path_for_python($json_path, $python_bin);
    local $ENV{PIPELINE_PYTHON_BIN} = $python_bin if defined($python_bin) && length($python_bin);
    local $ENV{SAS_ODA_STATUS_FILE} = _normalize_local_path_for_python($ENV{SAS_ODA_STATUS_FILE}, $python_bin)
      if length($ENV{SAS_ODA_STATUS_FILE} // '');
    if (defined($site_packages) && length($site_packages) && -d $site_packages) {
        local $ENV{PYTHONPATH} = length($ENV{PYTHONPATH} // '')
          ? "$site_packages:$ENV{PYTHONPATH}"
          : $site_packages;
        system { $python_bin } $python_bin, $py_path_for_python, $action, $args_path_for_python, $json_path_for_python;
    } else {
        system { $python_bin } $python_bin, $py_path_for_python, $action, $args_path_for_python, $json_path_for_python;
    }

    my $exit_code = $? >> 8;
    my $signal = $? & 127;
    my $result = {};
    if (-e $json_path && open(my $rfh, '<', $json_path)) {
        local $/;
        my $json = <$rfh>;
        close $rfh;
        eval { $result = decode_json($json) if defined $json && length $json; };
        if ($@) {
            $result = {
                status => 'error',
                error  => "Could not parse nonpersistent Python action result JSON: $@",
            };
        }
    } else {
        $result = {
            status => 'error',
            error  => 'Nonpersistent Python action helper did not produce a result JSON file.',
        };
    }

    unlink $args_path if defined $args_path && -e $args_path;
    unlink $json_path if defined $json_path && -e $json_path;
    unlink $py_path   if defined $py_path   && -e $py_path;

    $result = SAS_Java_Help::decorate_result($result);
    _report_one_shot_connection_lifecycle($result, $action);

    if (($exit_code != 0 || $signal != 0) && (!ref($result) || ($result->{status} // '') ne 'ok')) {
        my $detail = $result->{error} // 'unknown nonpersistent Python action failure';
        $detail .= " (exit=$exit_code, signal=$signal)";
        return {
            status => 'error',
            error  => $detail,
        };
    }

    return $result;
}

sub new {
    my ($class, %args) = @_;
    my ($local_macro_dir, $macro_dir_warning) =
      normalize_local_macro_dir($args{local_macro_dir});
    my $requested_persistent = $args{persistent} // 0;
    my $session_id = $args{session_id};
    if (!defined($session_id) || !length($session_id)) {
        $session_id = join('_', 'oneshot', $$, int(time() * 1000), int(rand(1_000_000)));
    }
    my $self = {
        local_macro_dir => $local_macro_dir,
        macro_dir_warning => $macro_dir_warning,
        open_html => $args{open_html} // 1,
        _session => undef,
        _transfer_session => undef,
        persistent => $requested_persistent ? 1 : 0,
        session_id => $session_id,
        requested_persistent => $requested_persistent,
        _prewarm_create_msg => '',
        _session_server_ready => 0,
        batch_dependencies => $args{batch_dependencies} // 0,
    };
    return bless $self, $class;
}

sub _dependency_scan_code {
    my ($code) = @_;
    return SAS_Source_Analysis::mask_macro_literals($code);
}

sub _warn_dependency_upload {
    my (%args) = @_;
    my $kind = $args{kind} // 'dependency';
    my $path = $args{path} // '';
    my $detail = $args{detail} // '';
    my $msg = "WARNING: Auto-uploading $kind detected by internal SAS dependency parsing";
    $msg .= " ($detail)" if length $detail;
    $msg .= ": $path" if length $path;
    $msg .= "\n";
    warn $msg;
}

sub _resolve_local_dependency_path {
    my ($self, $path) = @_;
    return '' unless defined $path && length $path;
    return $path if -e $path;

    my @candidates;
    push @candidates, File::Spec->catfile(getcwd(), $path)
      unless File::Spec->file_name_is_absolute($path);
    push @candidates, File::Spec->catfile($self->{local_macro_dir}, $path)
      if defined($self->{local_macro_dir}) && length($self->{local_macro_dir}) && !File::Spec->file_name_is_absolute($path);

    if ($path =~ m{^(?:~\/|/)} || $path =~ /[\\\/]/) {
        my $base = basename($path);
        if (defined $base && length $base) {
            push @candidates, File::Spec->catfile(getcwd(), $base);
            push @candidates, File::Spec->catfile($self->{local_macro_dir}, $base)
              if defined($self->{local_macro_dir}) && length($self->{local_macro_dir});
        }
    }

    my %seen;
    for my $candidate (@candidates) {
        next unless defined $candidate && length $candidate;
        next if $seen{$candidate}++;
        return $candidate if -e $candidate;
    }
    return '';
}

sub _is_builtin_macro_name {
    my ($name) = @_;
    return SAS_Source_Analysis::is_builtin_macro_name($name);
}

sub _find_local_macro_file {
    my ($self, $macro_name) = @_;
    return unless defined $macro_name && length $macro_name;
    my @bases;
    for my $extra (
        $ENV{SAS_ODA_VALIDATED_MACRO_DIR},
    ) {
        push @bases, $extra if defined $extra && length $extra && -d $extra;
    }
    my $cwd_macros = File::Spec->catdir(getcwd(), 'Macros');
    push @bases, $cwd_macros if -d $cwd_macros;
    push @bases, $self->{local_macro_dir}
      if defined $self->{local_macro_dir} && length $self->{local_macro_dir} && -d $self->{local_macro_dir};

    my $module_file = abs_path(__FILE__) || File::Spec->rel2abs(__FILE__);
    $module_file =~ s{\\}{/}g;
    my $module_dir = dirname($module_file);
    push @bases, $module_dir if -d $module_dir;

    my %seen;
    for my $base (@bases) {
        next unless defined $base && length $base;
        next if $seen{$base}++;
        my $direct = File::Spec->catfile($base, "$macro_name.sas");
        return $direct if -e $direct;
    }
    return;
}

sub _local_file_modified_epoch {
    my ($path) = @_;
    return unless defined $path && -e $path;
    my @st = stat($path);
    return $st[9] if @st;
    return;
}

sub _remote_macro_info_candidates {
    my ($self, $macro_name, $local_path) = @_;
    my @remote_paths;
    my $base = defined($local_path) && length($local_path) ? basename($local_path) : '';
    push @remote_paths, "~/Macros/$base" if length $base;
    push @remote_paths, "~/Macros/$macro_name.sas" if defined($macro_name) && length($macro_name);

    my %seen;
    for my $remote_path (@remote_paths) {
        next unless defined $remote_path && length $remote_path;
        next if $seen{lc $remote_path}++;
        my $info = eval { $self->fileinfo($remote_path) };
        next if $@;
        next unless ref($info) eq 'HASH';
        $info->{requested_path} = $remote_path;
        return $info if $info->{exists};
    }
    return;
}

sub _local_macro_should_overlay_remote {
    my ($self, $macro_name, $local_path) = @_;
    my $local_epoch = _local_file_modified_epoch($local_path);
    my $remote_info = $self->_remote_macro_info_candidates($macro_name, $local_path);
    my $remote_path = ref($remote_info) eq 'HASH'
      ? ($remote_info->{requested_path} || $remote_info->{path} || '')
      : ("~/Macros/" . basename($local_path || ''));

    if (ref($remote_info) ne 'HASH' || !$remote_info->{exists}) {
        return (1, "remote macro $remote_path is missing", $remote_info);
    }

    my $remote_epoch = $remote_info->{modified_epoch};
    if (defined($local_epoch) && defined($remote_epoch) && $local_epoch =~ /^\d+$/ && $remote_epoch =~ /^\d+$/) {
        if ($local_epoch > $remote_epoch) {
            return (1, "local macro is newer than $remote_path", $remote_info);
        }
        return (0, "remote macro $remote_path is same age or newer", $remote_info);
    }

    return (1, "could not compare timestamps with $remote_path, overlaying local macro", $remote_info);
}

sub _build_targeted_remote_macro_loader {
    my ($self, $macro_names_ref, $opts) = @_;
    return '' unless ref($macro_names_ref) eq 'ARRAY' && @$macro_names_ref;
    $opts = {} unless ref($opts) eq 'HASH';
    my $only_if_missing = $opts->{only_if_missing} ? 1 : 0;

    my @names = _expanded_targeted_remote_macro_names($macro_names_ref);
    return '' unless @names;

    my $code = <<'SAS';
%let _home=%sysfunc(pathname(HOME));
%let _macro_home=%sysfunc(pathname(HOME))/Macros;
SAS

    for my $name (@names) {
        next unless $name =~ /^[A-Za-z_]\w*$/;
        if (lc($name) eq 'macroparas') {
            # Automatic fallback only: explicit includes/local macros have
            # already been resolved. Recompile in-place, including in older
            # persistent helpers, without restarting SAS or clearing WORK.
            my $module_file = abs_path(__FILE__) || File::Spec->rel2abs(__FILE__);
            my $portable = File::Spec->catfile(dirname($module_file), '..',
                'examples', 'sas_macros', 'macroparas_portable.sas');
            open my $fh, '<:raw', $portable
              or die "Cannot read bundled portable macroparas: $portable: $!\n";
            my $source = do { local $/; <$fh> }; close $fh;
            print STDERR "Using bundled portable %macroparas fallback; original macro files remain unchanged.\n";
            $code .= "\n/* MCP4SAS portable macroparas fallback */\n" . $source . "\n";
            next;
        }
        my ($primary_dir, $fallback_dir) = lc($name) eq 'del_dir_recursive'
          ? ('&_macro_home', '&_home') : ('&_home', '&_macro_home');
        my ($primary, $fallback) = ("$primary_dir/$name.sas", "$fallback_dir/$name.sas");
        my $required_check = lc($name) eq 'del_dir_recursive'
          ? "%if not %sysmacexist(Del_Dir_Recursive) %then %put ERROR: Remote Del_Dir_Recursive macro could not be loaded;\n"
          : '';
        my $skip_if_compiled = $only_if_missing
          ? "%if %sysmacexist($name) %then %return;" : '';
        print STDERR "\nSASPy automatically preparing targeted remote macro loader\n",
                     "checking $primary (primary choice), then $fallback for: $name\n\n";
        $code .= qq{
%macro _pipeline_load_macro_tmp;
%local _pipeline_targeted_macro_path _pipeline_targeted_macro_error;
$skip_if_compiled
data _null_;
 length wanted entry \$256 root candidate selected \$4096 dirref fileref \$8 match_kind \$20;
 array roots[2] \$4096 _temporary_ ("$primary_dir" "$fallback_dir");
 wanted='$name.sas';
 selected=''; failed=0;
 /* Preserve existing exact-case resolution across both search folders. */
 do phase=1 to 2;
   do folder=1 to dim(roots);
     root=roots[folder];
     if phase=1 then do;
       candidate=cats(trim(root),'/',trim(wanted));
       rc=filename(fileref,trim(candidate));
       if rc=0 and fexist(fileref) then do;
         child=dopen(fileref);
         if child>0 then rc=dclose(child);
         else do; selected=candidate; match_kind='EXACT'; end;
       end;
       if not missing(fileref) then rc=filename(fileref);
     end;
     else do;
       matches=0;
       rc=filename(dirref,trim(root));
       handle=dopen(dirref);
       if handle>0 then do;
         do index=1 to dnum(handle);
           entry=dread(handle,index);
           if upcase(trim(entry))=upcase(trim(wanted)) then do;
             candidate=cats(trim(root),'/',trim(entry));
             rc=filename(fileref,trim(candidate));
             if rc=0 and fexist(fileref) then do;
               child=dopen(fileref);
               if child>0 then rc=dclose(child);
               else do;
                 matches+1; selected=candidate;
                 put 'MCP4SAS_MACRO_CANDIDATE: ' candidate;
               end;
             end;
             if not missing(fileref) then rc=filename(fileref);
           end;
         end;
         rc=dclose(handle);
       end;
       if not missing(dirref) then rc=filename(dirref);
       if matches>1 then do;
         put 'ERROR: Ambiguous case-insensitive macro filename: ' wanted ' in ' root;
         selected=''; failed=1;
       end;
       else if matches=1 then match_kind='CASE_INSENSITIVE';
     end;
     if not missing(selected) or failed then leave;
   end;
   if not missing(selected) or failed then leave;
 end;
 call symputx('_pipeline_targeted_macro_path',selected,'L');
 call symputx('_pipeline_targeted_macro_error',failed,'L');
 if not missing(selected) then put 'MCP4SAS_TARGETED_MACRO: $name ' match_kind ' ' selected;
run;
%if &_pipeline_targeted_macro_error %then %return;
%if %length(%superq(_pipeline_targeted_macro_path)) > 0 %then %do;
    %include "%superq(_pipeline_targeted_macro_path)";
%end;
%mend;
%_pipeline_load_macro_tmp;
%macro _pipeline_verify_macro_tmp;
$required_check
%mend;
%_pipeline_verify_macro_tmp;
};
    }
    return $code;
}

sub _expanded_targeted_remote_macro_names {
    my ($macro_names_ref) = @_;
    return () unless ref($macro_names_ref) eq 'ARRAY' && @$macro_names_ref;

    my %targeted_macro_dependencies;
    my %seen;
    my @names;
    for my $requested (@$macro_names_ref) {
        next unless defined($requested) && length($requested);
        $requested = 'Del_Dir_Recursive' if lc($requested) eq 'del_dir_recursive';
        next if _is_builtin_macro_name($requested);
        my @expanded = (
            @{ $targeted_macro_dependencies{lc $requested} || [] },
            $requested,
        );
        for my $name (@expanded) {
            next unless defined($name) && length($name);
            next if _is_builtin_macro_name($name);
            next if $seen{lc $name}++;
            push @names, $name;
        }
    }
    return @names;
}

sub _find_local_macro_bootstrap_helper {
    my ($self) = @_;
    my $module_file = abs_path(__FILE__) || File::Spec->rel2abs(__FILE__);
    $module_file =~ s{\\}{/}g;
    my $module_dir = dirname($module_file);
    my @candidates;
    push @candidates, $ENV{SAS_ODA_VALIDATED_MACRO_BOOTSTRAP}
      if defined $ENV{SAS_ODA_VALIDATED_MACRO_BOOTSTRAP} && length $ENV{SAS_ODA_VALIDATED_MACRO_BOOTSTRAP};
    push @candidates, File::Spec->catfile($module_dir, 'importallmacros_ue.sas');
    push @candidates, File::Spec->catfile($self->{local_macro_dir}, 'importallmacros_ue.sas')
      if defined $self->{local_macro_dir} && length $self->{local_macro_dir};

    my %seen;
    for my $path (@candidates) {
        next unless defined $path && length $path;
        my $resolved = File::Spec->file_name_is_absolute($path)
          ? $path
          : File::Spec->rel2abs($path);
        next if $seen{lc $resolved}++;
        next unless -e $resolved;
        $resolved = abs_path($resolved) || $resolved;
        return $resolved;
    }
    return;
}

sub _ensure_remote_macro_bootstrap_helper {
    my ($self) = @_;
    my $local_helper = $self->_find_local_macro_bootstrap_helper();
    return '' unless $local_helper;

    if ($ENV{SAS_ODA_REUSE_VERIFIED_MACRO_BOOTSTRAP_HELPER}) {
        warn "Reusing macro bootstrap helper verified by an earlier locus: $local_helper\n";
        return "Reusing previously verified remote macro bootstrap helper: " . basename($local_helper);
    }

    warn "Checking SAS ODA macro bootstrap helper upload/reuse: $local_helper\n";
    my $remote = eval {
        $self->upload(
            $local_helper,
            {
                progress_label => 'macro bootstrap helper: ' . basename($local_helper),
                skip_if_same   => 1,
                timeout_seconds => $MACRO_HELPER_UPLOAD_TIMEOUT_SECONDS,
                connection_purpose => 'macro bootstrap helper upload/reuse check',
                connection_next_step => 'open a separate one-shot connection for macro bootstrap and SAS code submission',
            }
        );
    };
    if ($remote && $remote !~ /^PYTHON ERROR/) {
        return "Checked/reused/uploaded macro bootstrap helper: $remote";
    }

    my $detail = $@ || $remote || 'unknown upload failure';
    die "Could not verify/upload macro bootstrap helper $local_helper before loading ~/Macros: $detail\n";
}

sub _replace_dependency_path {
    my ($code,$local,$remote)=@_;
    my @queue=([$local,$remote]);
    my %seen;
    my $source_length=length($code);
    while (@queue) {
        my @next;
        for my $pair (@queue) {
            my ($source,$target)=@$pair;
            next if length($source)>$source_length;
            next if $seen{$source}++;
            $code =~ s/\Q$source\E/$target/g;
            for my $quote ("'",'"') {
                my ($escaped_source,$escaped_target)=($source,$target);
                $escaped_source =~ s/\Q$quote\E/$quote$quote/g;
                $escaped_target =~ s/\Q$quote\E/$quote$quote/g;
                push @next,[$escaped_source,$escaped_target] if $escaped_source ne $source;
            }
        }
        @queue=@next;
    }
    return $code;
}

sub _local_include_graph {
    my ($self,$code)=@_;
    my (%nodes,%active,%names,@order,@root_edges);
    my $resolve=sub {
        my ($target,$base)=@_;
        return '' unless SAS_Source_Analysis::is_local_file_candidate($target);
        return '' if SAS_Source_Analysis::include_target_needs_runtime_resolution($target);
        return '' if $target =~ m{^(?:~/|https?://)};
        my @paths;
        my $absolute=File::Spec->file_name_is_absolute($target) || $target =~ m{^[A-Za-z]:[\\/]};
        push @paths,File::Spec->catfile($base,$target) if !$absolute && defined($base) && length($base);
        push @paths,$target;
        push @paths,File::Spec->catfile($self->{local_macro_dir},$target)
          if !$absolute && defined($self->{local_macro_dir});
        for my $path (@paths) {return abs_path($path) if -f $path;}
        return '';
    };
    my $visit;
    $visit=sub {
        my ($path)=@_;
        die "Cyclic local SAS include dependency: $path\n" if $active{$path};
        return if exists $nodes{$path};
        my $name=basename($path);
        die "Two dependency uploads have the same remote basename: $name\n"
          if exists($names{$name}) && $names{$name} ne $path;
        die "Dependency basename contains SAS macro/control characters: $name\n" if $name =~ /[&%\r\n\x00]/;
        $names{$name}=$path;
        $active{$path}=1;
        open my $fh,'<:raw',$path or die "Cannot read include dependency $path: $!\n";
        my $text=do {local $/;<$fh>};close $fh;
        my @edges;
        for my $target (@{SAS_Source_Analysis::include_targets($text)}) {
            my $child=$resolve->($target,dirname($path));
            next unless length $child;
            $visit->($child);
            push @edges,[$target,$child];
        }
        $nodes{$path}={text=>$text,edges=>\@edges};
        delete $active{$path};
        push @order,$path;
    };
    for my $target (@{SAS_Source_Analysis::include_targets($code)}) {
        my $path=$resolve->($target,$self->{_dependency_source_dir});
        next unless length $path;
        $visit->($path);
        push @root_edges,[$target,$path];
    }
    return {nodes=>\%nodes,order=>\@order,root_edges=>\@root_edges,
            nested=>scalar(grep {@{$nodes{$_}{edges}}} @order)
                    || scalar(grep {!-f $_->[0]} @root_edges)};
}

sub _process_dependencies {
    my ($self, $code) = @_;
    my @logs;
    push @logs, $self->{macro_dir_warning}
      if defined($self->{macro_dir_warning}) && length($self->{macro_dir_warning});
    my %uploaded;
    my @pending_uploads;
    my %pending_names;
    my $dependency_planning_error;
    my %pending_tokens;
    my %pending_include_paths;
    my $upload_dependency_file=sub {
        my ($path,$options)=@_;
        return $self->upload($path,$options) unless $self->{batch_dependencies};
        my $name=basename($path);
        if (exists($pending_names{$name}) && $pending_names{$name} ne $path) {
            $dependency_planning_error="Two dependency uploads have the same remote basename: $name\n";
            die $dependency_planning_error;
        }
        if ($name =~ /[&%\r\n\x00]/) {
            $dependency_planning_error="Dependency basename contains SAS macro/control characters: $name\n";
            die $dependency_planning_error;
        }
        $pending_names{$name}=$path;
        # Resolve each destination from the transfer result itself. Guessing
        # ODA HOME from an auth file is wrong when this runner targets local SAS.
        my $token='__MCP4SAS_DEP_'.$$.'_'.scalar(@pending_uploads).'__';
        $pending_tokens{$name}=$token;
        push @pending_uploads,{local_path=>$path,skip_if_same=>1,%{$options||{}}};
        return $token;
    };
    # A parent include must carry rewritten paths to its own local includes.
    # Keep user files untouched and transfer the complete graph in one batch.
    my $include_graph=$self->_local_include_graph($code);
    my $include_stage;
    my %prepared_include_destinations;
    if ($include_graph->{nested}) {
        my $home=$self->get_sas_home_path();
        die "Cannot resolve SAS HOME for nested include dependencies: ".($home//'')."\n"
          unless defined($home) && length($home) && $home !~ /^PYTHON ERROR:/;
        $home =~ s{[\\/]+$}{};
        my %remote=map {$_=>$home.'/'.basename($_)} @{$include_graph->{order}};
        %prepared_include_destinations=map {$remote{$_}=>1} @{$include_graph->{order}};
        $include_stage=File::Temp->newdir('sas_include_XXXXXX',DIR=>_runner_temp_dir());
        for my $path (@{$include_graph->{order}}) {
            my $node=$include_graph->{nodes}{$path};
            my $text=$node->{text};
            for my $edge (@{$node->{edges}}) {
                $text=_replace_dependency_path($text,$edge->[0],$remote{$edge->[1]});
            }
            my $staged=File::Spec->catfile("$include_stage",basename($path));
            open my $fh,'>:raw',$staged or die "Cannot stage include dependency $path: $!\n";
            print {$fh} $text;close $fh or die "Cannot finish include dependency $path: $!\n";
            my $destination=$upload_dependency_file->($staged,{skip_if_same=>0,progress_label=>'nested include: '.basename($path)});
            die "Cannot upload nested include dependency $path\n" unless $destination && $destination !~ /^PYTHON ERROR/;
            $uploaded{$path}=1;
        }
        for my $edge (@{$include_graph->{root_edges}}) {
            $code=_replace_dependency_path($code,$edge->[0],$remote{$edge->[1]});
        }
        push @logs,'Prepared recursive local include graph: '.scalar(@{$include_graph->{order}}).' source files; original files unchanged.';
    }
    my $scan_code = _dependency_scan_code($code);
    my $macro_code = SAS_Source_Analysis::macro_dependency_view($code);
    my $macro_autoload_enabled = _autoload_macros_enabled() ? 1 : 0;
    my $use_windows_autocall = length(_windows_autocall_dir()) ? 1 : 0;
    my $discover_macros = !$use_windows_autocall && ($ENV{SAS_ODA_MACRO_LOADING} // '') ne 'none';
    my %defined_in_code = map { lc($_) => 1 } ($macro_code =~ /%macro\s+([A-Za-z_]\w*)\b/ig);
    my @included_macro_calls;
    {
        # Definitions in a flat explicit %include also take precedence over
        # automatic fallback macros. No need to upload/replace them again.
        for my $path (@{$include_graph->{order}}) {
            my $view=SAS_Source_Analysis::macro_dependency_view($include_graph->{nodes}{$path}{text});
            $defined_in_code{lc $_}=1 for ($view =~ /%macro\s+([A-Za-z_]\w*)\b/ig);
            push @included_macro_calls, ($view =~ /%([A-Za-z_]\w*)\b(?!\s*:)/g)
              if $discover_macros;
        }
    }

    for my $path (@{SAS_Source_Analysis::include_targets($code)}) {
        next if $prepared_include_destinations{$path};
        if (-e $path && !$uploaded{$path}++) {
            _warn_dependency_upload(kind => '%include target', path => $path);
            my $remote = eval {
                $upload_dependency_file->(
                    $path,
                    {
                        progress_label => '%include target: ' . basename($path),
                    }
                );
            };
            if ($remote && $remote !~ /^PYTHON ERROR/) {
                push @logs, "Uploaded %include: $remote";
                # A plain transfer token loses the quoting depth of the path.
                # Keep the original spelling until the upload returns its
                # destination, including inside DOSUBL and CALL EXECUTE.
                if ($self->{batch_dependencies}) {
                    $pending_include_paths{basename($path)}=$path;
                } else {
                    $code = _replace_dependency_path($code,$path,$remote);
                }
            }
        }
    }

    # A %name: token declares a macro jump label, not a macro invocation.
    my @potential_macros = $discover_macros
        ? (($macro_code =~ /%([A-Za-z_]\w*)\b(?!\s*:)/g), @included_macro_calls) : ();
    my $header_includes = "";
    my @unresolved_macro_names;
    my %seen_macro_names;
    while (@potential_macros) {
        my $m_name=shift @potential_macros;
        next if _is_builtin_macro_name($m_name);
        next if $defined_in_code{lc $m_name};
        next if $seen_macro_names{lc $m_name}++;
        if (lc($m_name) eq 'del_dir_recursive') {
            # The remote file also defines recursiveDelete. Load that file
            # explicitly, independent of the global bootstrap or local overlays.
            push @unresolved_macro_names, 'Del_Dir_Recursive';
            next;
        }
        if ($macro_autoload_enabled) {
            push @unresolved_macro_names, $m_name;
            next;
        }
        my $local_m_path = $self->_find_local_macro_file($m_name);
        if (defined $local_m_path && -e $local_m_path && !$uploaded{$local_m_path}++) {
            # Follow helper macros referenced inside this local definition.
            # Compile all discovered definitions before executing the caller;
            # a parent macro being present does not make its helpers available.
            open my $macro_source,'<',$local_m_path or die "Cannot read macro dependency $local_m_path: $!\n";
            my $macro_text=do {local $/;<$macro_source>};close $macro_source;
            my $view=SAS_Source_Analysis::macro_dependency_view($macro_text);
            my %own=map {lc($_)=>1} ($view =~ /%macro\s+([A-Za-z_]\w*)\b/ig);
            push @potential_macros,grep {!$own{lc $_}} ($view =~ /%([A-Za-z_]\w*)\b(?!\s*:)/g);
            my ($should_overlay, $overlay_reason) =
              (1, 'global macro autoload disabled; targeted local macro overlay required');
            if ($should_overlay) {
                _warn_dependency_upload(kind => 'macro file', detail => "%$m_name", path => $local_m_path);
                my $remote = eval {
                    $upload_dependency_file->(
                        $local_m_path,
                        {
                            progress_label => "macro file for %$m_name: " . basename($local_m_path),
                        }
                    );
                };
                if ($remote && $remote !~ /^PYTHON ERROR/) {
                    push @logs, "Detected local macro: %$m_name. Uploaded overlay to $remote ($overlay_reason)";
                    $header_includes .= qq{%include "$remote";\n};
                } else {
                    push @logs, "Could not upload local macro overlay for %$m_name; falling back to remote/global macro resolution.";
                    push @unresolved_macro_names, $m_name;
                }
            } else {
                push @logs, "Detected local macro: %$m_name. Keeping ODA ~/Macros copy because $overlay_reason.";
                push @unresolved_macro_names, $m_name unless _autoload_macros_enabled();
            }
        } else {
            push @unresolved_macro_names, $m_name;
        }
    }

    if (!$macro_autoload_enabled && $discover_macros) {
        my $profile = $ENV{SASPY_CFGNAME} || $ENV{SASPY_CONFIG_NAME} || 'oda';
        my $needs_oda_autocall = lc($profile) eq 'oda'
          && (@unresolved_macro_names || length $header_includes);
        my $targeted_remote_loader = $self->_build_targeted_remote_macro_loader(\@unresolved_macro_names);
        if (length $targeted_remote_loader) {
            $header_includes = $targeted_remote_loader . "\n" . $header_includes;
            my @expanded_targeted_names = _expanded_targeted_remote_macro_names(\@unresolved_macro_names);
            push @logs, "Injected targeted remote macro loader for: " . join(', ', @expanded_targeted_names);
        }
        if ($needs_oda_autocall) {
            my $setup_path = File::Spec->catfile(dirname(abs_path(__FILE__)), 'sas_oda_autocall.sas');
            open my $setup, '<:raw', $setup_path or die "Cannot read ODA autocall setup: $setup_path: $!\n";
            my $setup_code = do { local $/; <$setup> };
            close $setup;
            $header_includes = $setup_code . "\n" . $header_includes;
            push @logs, 'Enabled targeted SAS ODA autocall setup for ~/Macros when available.';
        }
    } elsif (@unresolved_macro_names) {
        my @explicit_remote = grep {lc($_) eq 'del_dir_recursive' || lc($_) eq 'macroparas'} @unresolved_macro_names;
        if (@explicit_remote) {
            $header_includes = $self->_build_targeted_remote_macro_loader(
                \@explicit_remote,
                {only_if_missing => 1},
            ) . "\n" . $header_includes;
            push @logs, 'Injected targeted remote macro loader for: ' . join(', ', @explicit_remote);
        }
        my %seen;
        my @unique = grep { defined($_) && length($_) && !$seen{lc $_}++ } @unresolved_macro_names;
        push @logs, "Using colocated importallmacros_ue bootstrap for unresolved macros: " . join(', ', @unique);
        push @logs, 'No additional macro files were uploaded because importallmacros_ue.sas is treated as self-contained.';
    }

    my $upload_dependency = sub {
        my ($cmd, $path) = @_;
        # Paths rooted in SAS HOME are already remote. Treating ~/... as a
        # local dependency caused one SASPy connection per input/output after
        # the same files had already been transferred by the bulk manifest.
        return if $path =~ m{^(?:~/|/home/)} || $path =~ /&/;
        my $local_path = $self->_resolve_local_dependency_path($path);
        return unless $local_path && !$uploaded{$local_path}++;
        my $detail = $cmd;
        $detail =~ s/\s+$//;
        _warn_dependency_upload(kind => 'file dependency', detail => $detail, path => $path);
        my $remote = eval {
            $upload_dependency_file->(
                $local_path,
                {
                    progress_label => "file dependency ($detail): " . basename($local_path),
                }
            );
        };
        if ($remote && $remote !~ /^PYTHON ERROR/) {
            push @logs, "Detected $cmd dependency. Uploaded: $path -> $remote";
            $code =~ s/\Q$path\E/$remote/g;
        }
    };

    my $sas_path_regex = qr/(?i)\b(datafile\s*=\s*|outfile\s*=\s*|zip\s*=\s*|infile\s+|file\s+|filename\s+\S+\s+|libname\s+\S+\s+)(["'])([^"']+)\2/;
    while ($scan_code =~ /$sas_path_regex/g) {
        my ($cmd, $quote, $path) = ($1, $2, $3);
        $upload_dependency->($cmd, $path);
    }

    my $sas_unquoted_assignment_regex = qr/(?i)\b(datafile\s*=\s*|outfile\s*=\s*|zip\s*=\s*)([^\s,;\)\r\n]+)/;
    while ($scan_code =~ /$sas_unquoted_assignment_regex/g) {
        my ($cmd, $path) = ($1, $2);
        next unless defined $path && length $path;
        next if $path =~ /^["']/;
        $upload_dependency->($cmd, $path);
    }

    die $dependency_planning_error if $dependency_planning_error;
    if (@pending_uploads) {
        my $transferred=$self->transfer_many({uploads=>\@pending_uploads,archive_transfers=>1});
        die "Dependency bulk upload failed: ".(ref($transferred)?'incomplete transfer result':($transferred // 'no result'))."\n"
          unless ref($transferred) eq 'HASH' && ref($transferred->{uploads}) eq 'ARRAY'
            && @{$transferred->{uploads}}==@pending_uploads;
        my %resolved;
        for my $entry (@{$transferred->{uploads}}) {
            my $remote=$entry->{remote_path} // '';
            my $name=basename($remote);
            die "Unexpected dependency upload destination: $remote\n" unless $remote && exists($pending_tokens{$name}) && !$resolved{$name}++;
            my $token=$pending_tokens{$name};
            $header_includes=_replace_dependency_path($header_includes,$token,$remote);
            $code=_replace_dependency_path($code,$pending_include_paths{$name} // $token,$remote);
            @logs=map {_replace_dependency_path($_,$token,$remote)} @logs;
        }
        push @logs,'Batched '.scalar(@pending_uploads).' local macro/input dependencies in one transfer request.';
    }
    return ($header_includes . $code, join("\n", @logs));
}

sub _guard_redirected_sas_log {
    my ($code)=@_;
    return $code unless SAS_Source_Analysis::mask_noncode($code) =~ /\bproc\s+printto\b/i;
    # PRINTTO can hide fatal log lines. Reset stale status before this job,
    # restore logging afterwards and surface error condition codes (8+).
    return "%let syscc=0;\n" . $code . <<'SAS_STATUS';

proc printto; run;
%macro _mcp4sas_printto_status;
  %if %sysevalf(&syscc >= 8,boolean) %then
    %put ERROR: SAS submission ended with SYSCC=&syscc - inspect the redirected SAS log for details.;
%mend;
%_mcp4sas_printto_status;
%sysmacdelete _mcp4sas_printto_status;
SAS_STATUS
}

sub run_code {
    my ($self, $sas_code) = @_;
    $sas_code = SAS_Source_Analysis::without_source_bom($sas_code);
    my $requested_autocall_dir = _windows_autocall_dir();
    my $autocall_dir = _available_windows_autocall_dir($requested_autocall_dir);
    my $use_windows_fallback = length($requested_autocall_dir) && !length($autocall_dir);
    warn "Windows SAS autocall library is unavailable; enabling the GitHub macro bootstrap: $requested_autocall_dir\n"
        if $use_windows_fallback;
    local $ENV{SAS_LOCAL_MACRO_DIR} = $autocall_dir if length $requested_autocall_dir;
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = 1 if $use_windows_fallback;
    my ($processed_code, $dep_logs) = $self->_process_dependencies($sas_code);
    $processed_code = SAS_Local_Home::expand_code_paths($processed_code, $ENV{SAS_LOCAL_HOME_DIR});
    $processed_code = _guard_redirected_sas_log($processed_code);
    if (length $autocall_dir) {
        warn "Using Windows SAS autocall library: $autocall_dir\n";
        $processed_code = SAS_Local_Home::windows_autocall_code($autocall_dir) . $processed_code;
    }
    # Preserve exactly the character string sent to Python, including resolved
    # dependencies, before any SAS execution. Large sources may use %INCLUDE.
    if (length($ENV{SAS_ODA_STATUS_FILE} // '')) {
        my $submitted_path = File::Spec->catfile(dirname($ENV{SAS_ODA_STATUS_FILE}), 'submitted.sas');
        open my $submitted_fh, '>:raw:encoding(UTF-8)', $submitted_path
          or die "Cannot preserve submitted SAS source $submitted_path: $!\n";
        print {$submitted_fh} $processed_code;
        close $submitted_fh or die "Cannot finish submitted SAS source $submitted_path: $!\n";
    }
    my $has_local_macro_upload = ($dep_logs // '') =~ /Uploaded overlay to/ ? 1 : 0;
    my $has_targeted_remote_loader = ($dep_logs // '') =~ /Injected targeted remote macro loader/ ? 1 : 0;
    my $macro_autoload_enabled = _autoload_macros_enabled() ? 1 : 0;
    my $disable_global_macro_bootstrap = $macro_autoload_enabled ? 0 : 1;
    $self->_start_server_if_needed() if $self->{persistent} && $self->{session_id};
    if ($macro_autoload_enabled && !$disable_global_macro_bootstrap) {
        if ($has_targeted_remote_loader || $has_local_macro_upload) {
            warn "Loading all SAS macros from ~/Macros via importallmacros_ue; this can take a few minutes on a fresh SAS ODA session. Reuse --persistent --session-id <id> to avoid repeating this bootstrap.\n";
        }
        my $macro_bootstrap_dep_log = $self->_ensure_remote_macro_bootstrap_helper();
        if (defined $macro_bootstrap_dep_log && length $macro_bootstrap_dep_log) {
            $dep_logs = length($dep_logs)
              ? join("\n", $dep_logs, $macro_bootstrap_dep_log)
              : $macro_bootstrap_dep_log;
        }
        if ($has_targeted_remote_loader) {
            my $msg = 'Keeping global importallmacros_ue bootstrap enabled for SAS submit; targeted remote macro loading is supplemental only.';
            $dep_logs = length($dep_logs) ? join("\n", $dep_logs, $msg) : $msg;
        } elsif ($has_local_macro_upload) {
            my $msg = 'Keeping global importallmacros_ue bootstrap enabled before uploaded local macro %include blocks, so ~/Macros are loaded first.';
            $dep_logs = length($dep_logs) ? join("\n", $dep_logs, $msg) : $msg;
        }
    } else {
        my $disable_msg = length($autocall_dir)
            ? 'Using the configured Windows SAS autocall library for this submit.'
            : 'Global importallmacros_ue bootstrap disabled via SAS_ODA_AUTOLOAD_MACROS=0 for this submit.';
        $dep_logs = length($dep_logs)
          ? join("\n", $dep_logs, $disable_msg)
          : $disable_msg;
    }

    my $result;
    my $macro_bootstrap_meta;
    local $ENV{SAS_ODA_AUTOLOAD_MACROS} = 0 if $disable_global_macro_bootstrap;
    if ($self->{requested_persistent} && $self->{session_id}) {
        my $load_macros = (_autoload_macros_enabled() && !$disable_global_macro_bootstrap) ? 1 : 0;
        my $submit_timeout = _effective_persistent_submit_timeout_seconds(
            load_macros => $load_macros,
        );
        $self->_start_server_if_needed();
        my $resp = _call_session_server(
            {
                cmd         => 'submit',
                session_id  => $self->{session_id},
                code        => $processed_code,
                load_macros => $load_macros,
            },
            $submit_timeout,
        );
        if ($load_macros
            && _session_server_error_is_transport($resp)
            && _session_server_progress_is_macro_bootstrap($resp->{last_progress})
            && !$self->{_macro_bootstrap_transport_retry_in_progress}) {
            warn "Warning: persistent-session SAS macro bootstrap hit a transport failure; restarting the local SAS ODA session server and retrying this submit once.\n";
            local $self->{_macro_bootstrap_transport_retry_in_progress} = 1;
            $self->_restart_session_server();
            $resp = _call_session_server(
                {
                    cmd         => 'submit',
                    session_id  => $self->{session_id},
                    code        => $processed_code,
                    load_macros => $load_macros,
                },
                $submit_timeout,
            );
        }
        my $resp_log = '';
        my $resp_lst = '';
        if (ref $resp eq 'HASH') {
            $resp_log = $resp->{log} // $resp->{server_log_tail} // '';
            $resp_lst = $resp->{lst} // '';
            $macro_bootstrap_meta = $resp->{macro_bootstrap_meta} if ref($resp->{macro_bootstrap_meta}) eq 'HASH';
        }
        if (!$resp || ($resp->{status} && $resp->{status} ne 'ok')) {
            if (_session_server_error_is_transport($resp)) {
                warn "Warning: persistent-session SAS submit hit a transport/timeout failure; restarting the local SAS ODA session server so the next run starts cleanly.\n";
                $self->_restart_session_server();
            }
            return { error => $resp->{error} // 'session server error', log => $resp_log, lst => $resp_lst, dep_logs => $dep_logs };
        }
        $result = [ $resp_log, $resp_lst, undef ];
    } else {
        my $resp = eval { _run_nonpersistent_sas_logic_via_python($processed_code) };
        if ($@) {
            return { error => $@, log => '', lst => '', dep_logs => $dep_logs };
        }
        if (!$resp || ($resp->{status} // '') ne 'ok') {
            return {
                error => $resp->{error} // 'inline SAS Python helper error',
                log => $resp->{log} // '',
                lst => $resp->{lst} // '',
                dep_logs => $dep_logs,
            };
        }
        $macro_bootstrap_meta = $resp->{macro_bootstrap_meta} if ref($resp->{macro_bootstrap_meta}) eq 'HASH';
        $result = [ $resp->{log} // '', $resp->{lst} // '', undef ];
    }

    if ($@ || !$result || $result->[0] eq "ERROR") {
        return { error => $@ // ($result ? $result->[1] : 'unknown error'), log => "", lst => "", dep_logs => $dep_logs };
    }

    my $output = "";
    my $htmlfilename="";
    if ($self->{open_html} && $result->[1] && length($result->[1]) > 100) {
        my $fh;
        ($fh, $htmlfilename) = tempfile(TEMPLATE => 'sas_res_XXXXX', SUFFIX => '.html', UNLINK => 0, DIR => _runner_temp_dir());
        binmode $fh, ':encoding(UTF-8)' or die "Cannot set UTF-8 encoding for $htmlfilename: $!\n";
        print $fh $result->[1];
        close $fh;
#        system("cygstart", $htmlfilename);
        $output = "HTML output saved to: $htmlfilename\n";
    }

    if (ref($macro_bootstrap_meta) eq 'HASH' && keys %{$macro_bootstrap_meta}) {
        my @notes;
        push @notes, "Bootstrap Start: " . $macro_bootstrap_meta->{started_at}
          if defined($macro_bootstrap_meta->{started_at}) && length($macro_bootstrap_meta->{started_at});
        push @notes, "Bootstrap End: " . $macro_bootstrap_meta->{finished_at}
          if defined($macro_bootstrap_meta->{finished_at}) && length($macro_bootstrap_meta->{finished_at});
        push @notes, "Bootstrap Elapsed Seconds: " . $macro_bootstrap_meta->{elapsed_seconds}
          if defined($macro_bootstrap_meta->{elapsed_seconds}) && $macro_bootstrap_meta->{elapsed_seconds} ne '';
        push @notes, "Bootstrap OK: " . ($macro_bootstrap_meta->{ok} // '')
          if defined($macro_bootstrap_meta->{ok}) && length($macro_bootstrap_meta->{ok});
        push @notes, "Debug Macro Preexisted (diagnostic only): " . ($macro_bootstrap_meta->{debug_macro_exists} // '')
          if defined($macro_bootstrap_meta->{debug_macro_exists}) && length($macro_bootstrap_meta->{debug_macro_exists});
        push @notes, "Bootstrap Skipped: " . ($macro_bootstrap_meta->{skipped} // '')
          if defined($macro_bootstrap_meta->{skipped}) && length($macro_bootstrap_meta->{skipped});
        push @notes, "Bootstrap Warning: " . (($macro_bootstrap_meta->{warning}) ? 1 : 0)
          if exists $macro_bootstrap_meta->{warning};
        push @notes, "Bootstrap-only SAS log: " . $macro_bootstrap_meta->{log_path}
          if defined($macro_bootstrap_meta->{log_path}) && length($macro_bootstrap_meta->{log_path});
        if (@notes) {
            my $bootstrap_note = "=== Macro Bootstrap Diagnostics ===\n" . join("\n", @notes);
            $dep_logs = length($dep_logs) ? join("\n\n", $dep_logs, $bootstrap_note) : $bootstrap_note;
        }
    }

    return {
        log => $result->[0],
        lst => $result->[1],
        dep_logs => $dep_logs,
        output => $output,
        htmlfilename=> $htmlfilename,
        macro_bootstrap_meta => $macro_bootstrap_meta,
    };
}

sub run_file {
    my ($self, $sas_file) = @_;
    open my $fh, '<', $sas_file or die "Could not open file: $!";
    my $sas_code = do { local $/; <$fh> };
    close $fh;
    local $self->{_dependency_source_dir}=dirname(abs_path($sas_file)||File::Spec->rel2abs($sas_file));
    return $self->run_code($sas_code);
}

sub filesindir {
    my ($self, $remote_path) = @_;
    if ($self->{persistent} && $self->{session_id}) {
        my $resp = $self->_call_persistent_session_server(
            { cmd => 'dirlist', session_id => $self->{session_id}, remote_path => $remote_path },
            $SERVER_METADATA_TIMEOUT_SECONDS,
            'remote dir listing',
        );
        return $resp->{files} if $resp && ($resp->{status} // '') eq 'ok';
        return "PYTHON ERROR: " . ($resp->{error} // 'session server error');
    }
    my $resp = _run_nonpersistent_python_action(
        'dirlist',
        {
            remote_path => $remote_path,
        }
    );
    return $resp->{value} if $resp && ($resp->{status} // '') eq 'ok';
    return "PYTHON ERROR: " . ($resp->{error} // 'nonpersistent dirlist error');
}

sub fileinfo {
    my ($self, $remote_path, $opts) = @_;
    $opts = {} unless ref($opts) eq 'HASH';
    if ($self->{persistent} && $self->{session_id}) {
        my $resp = $self->_call_persistent_session_server(
            { cmd => 'fileinfo', session_id => $self->{session_id}, remote_path => $remote_path },
            $SERVER_METADATA_TIMEOUT_SECONDS,
            'remote file-info lookup',
        );
        return $resp->{info} if $resp && ($resp->{status} // '') eq 'ok';
        return "PYTHON ERROR: " . ($resp->{error} // 'session server error');
    }
    my $resp = _run_nonpersistent_python_action(
        'fileinfo',
        {
            remote_path => $remote_path,
            connection_purpose => $opts->{connection_purpose},
            connection_next_step => $opts->{connection_next_step},
        }
    );
    return $resp->{value} if $resp && ($resp->{status} // '') eq 'ok';
    return "PYTHON ERROR: " . ($resp->{error} // 'nonpersistent fileinfo error');
}

sub upload {
    my ($self, $local_path, $opts) = @_;
    $opts = {} unless ref($opts) eq 'HASH';
    my $progress_label = $opts->{progress_label} // '';
    my $skip_if_same = exists $opts->{skip_if_same} ? ($opts->{skip_if_same} ? 1 : 0) : 1;
    # SASPy's direct upload uses a single-quoted destination. Transfer through
    # a safely named archive when the actual filename contains an apostrophe.
    if (File::Basename::basename($local_path) =~ /'/) {
        my $resp = _run_nonpersistent_python_action('bulk_transfer', {
            uploads => [{ local_path => $local_path, progress_label => $progress_label,
                          skip_if_same => $skip_if_same }],
            archive_transfers => 1,
        });
        if ($resp && ($resp->{status} // '') eq 'ok') {
            my $path = $resp->{value}{uploads}[0]{remote_path};
            _remember_uploaded_file_match($path, $local_path);
            return $path;
        }
        return "PYTHON ERROR: " . ($resp->{error} // 'quoted filename archive upload failed');
    }
    my $remote_home = '';
    my $remote_path = '';
    if ($skip_if_same) {
        $remote_home = $self->get_sas_home_path();
        if (defined($remote_home) && $remote_home !~ /^PYTHON ERROR:/ && length($remote_home)) {
            $remote_path = $remote_home;
            $remote_path =~ s{[\\/]+$}{};
            $remote_path .= '/' . File::Basename::basename($local_path);
            my $remote_info = eval {
                $self->fileinfo(
                    $remote_path,
                    {
                        connection_purpose => $opts->{connection_purpose},
                        connection_next_step => $opts->{connection_next_step},
                    }
                )
            };
            if (ref($remote_info) eq 'HASH' && _cached_remote_file_matches_local_upload($remote_info, $local_path)) {
                my $display_label = $progress_label || ('dependency upload: ' . File::Basename::basename($local_path));
                warn "Upload step: $display_label -> $remote_path already matches cached local size/creation-time; skipping upload.\n";
                return $remote_path;
            }
        }
    }
    my $timeout_seconds = _effective_upload_timeout_seconds(
        local_path      => $local_path,
        timeout_seconds => $opts->{timeout_seconds},
    );
    if ($self->_should_use_direct_upload_for_persistent_session(local_path => $local_path)) {
        my $threshold_bytes = _persistent_direct_upload_threshold_bytes();
        warn "Using direct SAS ODA upload path for large persistent transfer ($local_path, threshold=${threshold_bytes} bytes) to avoid long-lived session-server socket stalls.\n";
        my $resp = _run_nonpersistent_python_action(
            'upload',
            {
                local_path     => $local_path,
                progress_label => $progress_label,
                skip_if_same   => $skip_if_same ? 1 : 0,
            }
        );
        if ($resp && ($resp->{status} // '') eq 'ok') {
            _remember_uploaded_file_match($resp->{value}, $local_path);
            return $resp->{value};
        }
        return "PYTHON ERROR: " . ($resp->{error} // 'direct upload failure');
    }
    if ($self->{persistent} && $self->{session_id}) {
        my $resp = $self->_call_persistent_session_server(
            {
                cmd            => 'upload',
                session_id     => $self->{session_id},
                local_path     => $local_path,
                progress_label => $progress_label,
                skip_if_same   => $skip_if_same,
            },
            $timeout_seconds,
            'remote upload',
        );
        if ($resp && ($resp->{status} // '') eq 'ok') {
            _remember_uploaded_file_match($resp->{remote_path}, $local_path);
            return $resp->{remote_path};
        }
        return "PYTHON ERROR: " . ($resp->{error} // 'session server error');
    }
    my $resp = _run_nonpersistent_python_action(
        'upload',
        {
            local_path     => $local_path,
            progress_label => $progress_label,
            skip_if_same   => $skip_if_same ? 1 : 0,
            connection_purpose => $opts->{connection_purpose},
            connection_next_step => $opts->{connection_next_step},
        }
    );
    if ($resp && ($resp->{status} // '') eq 'ok') {
        _remember_uploaded_file_match($resp->{value}, $local_path);
        return $resp->{value};
    }
    return "PYTHON ERROR: " . ($resp->{error} // 'nonpersistent upload error');
}

sub download {
    my ($self, $remote_path, $local_path) = @_;
    if ($self->{persistent} && $self->{session_id}) {
        my $resp = $self->_call_persistent_session_server(
            { cmd => 'download', session_id => $self->{session_id}, remote_path => $remote_path, local_path => $local_path },
            $SERVER_DOWNLOAD_TIMEOUT_SECONDS,
            'remote download',
        );
        return $resp->{local_path} if $resp && ($resp->{status} // '') eq 'ok';
        return "PYTHON ERROR: " . ($resp->{error} // 'session server error');
    }
    my $resp = _run_nonpersistent_python_action(
        'download',
        {
            remote_path => $remote_path,
            local_path  => $local_path,
        }
    );
    return $resp->{value} if $resp && ($resp->{status} // '') eq 'ok';
    return "PYTHON ERROR: " . ($resp->{error} // 'nonpersistent download error');
}

sub _display_download_progress {
    my ($event) = @_;
    my ($bytes,$total) = @$event{qw(bytes total)};
    return unless ($event->{direction} // '') eq 'download'
        && defined($bytes) && $bytes =~ /^\d+\z/ && defined($total) && $total =~ /^\d+\z/
        && $total > 0 && $bytes <= $total;
    my $name = $event->{name} // '';
    $name =~ s{.*[\\/]}{}s;
    $name =~ s/[\x00-\x1f\x7f]/?/g;
    my $pct = int($bytes * 100 / $total);
    my $filled = int($pct * 24 / 100);
    my $bar = '#' x $filled . '-' x (24 - $filled);
    s/(?<=\d)(?=(?:\d{3})+\z)/,/g for ($bytes,$total);
    printf STDERR "Download progress [%s] [%s] %3d%% (%s/%s bytes)\n", $name, $bar, $pct, $bytes, $total;
}

sub transfer_many {
    my ($self, $payload) = @_;
    $payload = {} unless ref($payload) eq 'HASH';
    my $has_uploads = @{ $payload->{uploads} || [] };
    my $has_downloads = @{ $payload->{downloads} || [] };
    my $upload_bytes = _bulk_upload_bytes($payload);
    # Large persistent uploads use a dedicated SASPy connection, just like
    # individual large files. The named submit session and its WORK stay open.
    if ($has_uploads && !$has_downloads
        && $self->_should_use_direct_upload_for_persistent_session(size_bytes => $upload_bytes)) {
        warn "Using direct SASPy transfer for persistent bulk upload ($upload_bytes bytes).\n";
        my $resp = _run_nonpersistent_python_action('bulk_transfer', $payload);
        return $resp->{value} if $resp && ($resp->{status} // '') eq 'ok';
        return "PYTHON ERROR: " . ($resp->{error} // 'direct bulk upload error');
    }
    if ($self->{persistent} && $self->{session_id}) {
        my $timeout = $has_uploads
            ? _effective_upload_timeout_seconds(size_bytes => $upload_bytes) : 0;
        $timeout += $SERVER_DOWNLOAD_TIMEOUT_SECONDS
            if $has_downloads && (!$has_uploads || $timeout > 0);
        my $resp = $self->_call_persistent_session_server(
            {cmd => 'bulk_transfer', session_id => $self->{session_id},
                payload => { %$payload, transfer_progress => $has_downloads ? 1 : 0 }},
            $timeout,
            'persistent bulk transfer');
        return $resp->{value} if $resp && ($resp->{status} // '') eq 'ok';
        return "PYTHON ERROR: " . ($resp->{error} // 'persistent bulk transfer error');
    }
    my $resp = _run_nonpersistent_python_action('bulk_transfer', $payload);
    return $resp->{value} if $resp && ($resp->{status} // '') eq 'ok';
    return "PYTHON ERROR: " . ($resp->{error} // 'nonpersistent bulk transfer error');
}

sub delete {
    my ($self, $remote_file, $remote_dir) = @_;
    if ($self->{persistent} && $self->{session_id}) {
        my $resp = $self->_call_persistent_session_server(
            { cmd => 'delete', session_id => $self->{session_id}, remote_file => $remote_file, remote_dir => $remote_dir },
            $SERVER_DELETE_TIMEOUT_SECONDS,
            'remote delete',
        );
        return $resp->{msg} if $resp && ($resp->{status} // '') eq 'ok';
        return "PYTHON ERROR: " . ($resp->{error} // 'session server error');
    }
    my $resp = _run_nonpersistent_python_action(
        'delete',
        {
            remote_file => $remote_file,
            remote_dir  => $remote_dir,
        }
    );
    return $resp->{value} if $resp && ($resp->{status} // '') eq 'ok';
    return "PYTHON ERROR: " . ($resp->{error} // 'nonpersistent delete error');
}

sub delete_many {
    my ($self, $targets) = @_;
    $targets = [] unless ref($targets) eq 'ARRAY';
    if ($self->{persistent} && $self->{session_id}) {
        my @results;
        for my $item (@{$targets}) {
            $item = {} unless ref($item) eq 'HASH';
            my $remote_file = $item->{remote_file} // '';
            my $remote_dir  = $item->{remote_dir} // '';
            my $msg = $self->delete($remote_file, $remote_dir);
            return $msg if !defined($msg) || $msg =~ /^PYTHON ERROR:/;
            push @results, { remote_file => $remote_file, remote_dir => $remote_dir };
        }
        return \@results;
    }
    my $resp = _run_nonpersistent_python_action('bulk_delete', { targets => $targets });
    return $resp->{value} if $resp && ($resp->{status} // '') eq 'ok';
    return "PYTHON ERROR: " . ($resp->{error} // 'nonpersistent bulk delete error');
}

sub _configured_oda_remote_home {
    my $explicit = $ENV{SAS_ODA_REMOTE_HOME} // '';
    return $explicit if $explicit =~ m{^/home/[A-Za-z0-9._-]+$};

    my $local_home = $ENV{HOME} // '';
    my $authfile = length($local_home) ? File::Spec->catfile($local_home, '.authinfo') : '';
    if (length($authfile) && -r $authfile && open(my $fh, '<', $authfile)) {
        while (my $line = <$fh>) {
            my @fields = split /\s+/, $line;
            next unless @fields == 5 && $fields[1] eq 'user' && $fields[3] eq 'password';
            my $user = $fields[2] // '';
            $user =~ s/\@.*$//;
            if ($user =~ /^[A-Za-z0-9._-]+$/ && $user !~ /^(?:admin|root)$/i) {
                close $fh;
                return "/home/$user";
            }
        }
        close $fh;
    }
    return '';
}

sub get_sas_home_path {
    my ($self) = @_;
    my $profile=$ENV{SASPY_CFGNAME} // $ENV{SASPY_CONFIG_NAME} // 'oda';
    my $configured_home = lc($profile) eq 'oda' ? _configured_oda_remote_home() : '';
    return $configured_home if length $configured_home;
    if ($self->{persistent} && $self->{session_id}) {
        my $resp = $self->_call_persistent_session_server(
            { cmd => 'gethome', session_id => $self->{session_id} },
            $SERVER_GETHOME_TIMEOUT_SECONDS,
            'remote home lookup',
        );
        return $resp->{home} if $resp && ($resp->{status} // '') eq 'ok';
        return "PYTHON ERROR: " . ($resp->{error} // 'session server error');
    }
    my $resp = _run_nonpersistent_python_action('gethome', {});
    return $resp->{value} if $resp && ($resp->{status} // '') eq 'ok';
    return "PYTHON ERROR: " . ($resp->{error} // 'nonpersistent gethome error');
}

=head1 DESCRIPTION

SAS_ODA_Runner provides a Perl interface to run SAS code on remote ODA systems using saspy.
It handles automatic dependency resolution, file uploads/downloads, and macro management.

=head1 METHODS

=head2 new(%args)

Creates a new SAS_ODA_Runner instance.

    my $runner = SAS_ODA_Runner->new(
        local_macro_dir => './macros',  # Directory containing SAS macros (optional, default: './')
        open_html => 1,                 # Auto-open HTML output in browser (optional, default: 1)
    );

=head2 run_code($sas_code)

Executes SAS code and returns results.

    my $result = $runner->run_code('proc print data=sashelp.class; run;');

    # Returns hashref with keys:
    # - log: SAS log output
    # - lst: SAS listing/HTML output
    # - dep_logs: Dependency processing logs
    # - output: Path to HTML file if generated
    # - error: Error message if execution failed

=head2 run_file($sas_file)

Reads and executes a SAS file.

    my $result = $runner->run_file('/path/to/script.sas');

=head2 upload($local_path)

Uploads a local file to the remote SAS system.

    my $remote_path = $runner->upload('/local/file.txt');

=head2 download($remote_path, $local_path)

Downloads a file from the remote SAS system.

    $runner->download('/remote/file.txt', '/local/path/');

=head2 get_sas_home_path()

Gets the SAS home directory path on the remote system.

    my $sas_home = $runner->get_sas_home_path();

=head1 FEATURES

- Automatic %include file uploads
- Macro detection and dependency resolution
- Data file and INFILE/OUTFILE path handling
- Session persistence across multiple calls
- HTML output generation

=head1 EXAMPLE

    use SAS_ODA_Runner;

    my $runner = SAS_ODA_Runner->new(local_macro_dir => './my_macros');

    my $result = $runner->run_code(q{
        %my_macro(param1=value1);
        proc means data=sashelp.class;
        run;
    });

    die $result->{error} if $result->{error};
    print "Log:\n", $result->{log};

=head1 AUTHOR

Your Organization

=cut

1;
