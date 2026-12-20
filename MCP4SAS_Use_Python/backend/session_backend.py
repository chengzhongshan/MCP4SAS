#!/usr/bin/env python3
import socket, threading, json, struct, time, sys, traceback
from contextlib import contextmanager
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
    if SUBMIT_HEARTBEAT_SECONDS <= 0 or 'sasiocom' in type(getattr(sess, '_io', None)).__module__:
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

def poll_local_file_progress(local_path, total_size, stop_event, label, report=None):
    last_pct = -1
    last_report = 0.0
    try:
        while not stop_event.is_set():
            try:
                # Windows directory metadata may lag while SASPy holds the file open.
                with open(local_path, 'rb') as target:
                    size = target.seek(0, os.SEEK_END)
                pct = int((size * 100) / max(int(total_size or 1), 1))
                now = time.time()
                if pct != last_pct and (pct >= last_pct + 1 or now - last_report >= 5):
                    if report:
                        report(size)
                    else:
                        print_upload_progress(label, size, total_size, done=False)
                    last_pct = pct
                    last_report = now
            except Exception:
                pass
            stop_event.wait(0.5 if report else 1.5)
    finally:
        pass

def poll_remote_upload_progress(session_id, remote_path, local_size, stop_event, label=None, report=None):
    poll_sess = None
    last_pct = -1
    last_report = 0.0
    progress_label = label or f"Upload progress [{session_id}]"
    try:
        while not stop_event.is_set():
            try:
                if poll_sess is None:
                    poll_sess = open_sas_session()
                info = run_fileinfo(poll_sess, remote_path)
                size = info.get('size') or 0
                pct = int((size * 100) / max(int(local_size or 1), 1))
                now = time.time()
                if pct != last_pct and (pct >= last_pct + 1 or now - last_report >= 5):
                    if report:
                        report(size)
                    else:
                        print_upload_progress(progress_label, size, local_size, done=False)
                    last_pct = pct
                    last_report = now
            except Exception:
                if report:
                    return  # A monitor login failure must never retry the upload.
            stop_event.wait(3.0)
    finally:
        try:
            if poll_sess is not None:
                poll_sess.endsas()
        except Exception:
            pass

@contextmanager
def transfer_progress(conn, direction, path, total):
    """Send measured bytes over the current RPC. Only a verified copy gets 100%."""
    stopped = threading.Event()
    writing = threading.Lock()
    name = os.path.basename(path)
    last = -1
    previous_size = None
    if direction == 'download':
        try:
            previous_size = os.path.getsize(path)
        except OSError:
            pass  # Most downloads create a new file.

    def report(size, final=False):
        nonlocal last
        with writing:
            # A monitor can finish a slow metadata request after the main
            # transfer. Never interleave that frame with the final RPC reply.
            if not final and (stopped.is_set() or size >= total):
                return
            # SASPy may still be opening a destination left by a previous run.
            if last == 0 and size == previous_size and not final:
                return
            percent = size * 100 // total
            if percent <= last:
                return
            last = percent
            send_framed_json(conn, dict(status='progress',kind='transfer',direction=direction,
                                        name=name,bytes=size,total=total))

    report(0)
    if direction == 'upload':
        # SASPy cannot query the connection that is busy writing the file.
        target, args = poll_remote_upload_progress, (None, path, total, stopped)
    else:
        target, args = poll_local_file_progress, (path, total, stopped, None)
    monitor = threading.Thread(target=target,args=args,kwargs={'report':report},daemon=True)
    monitor.start()
    try:
        yield
    finally:
        with writing:
            stopped.set()
        monitor.join(timeout=1)
    report(total, final=True)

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





def configure_local_templates(sess):
    import re
    cfg = getattr(getattr(sess, '_io', None), 'sascfg', None)
    if getattr(cfg, 'iomhost', None) or getattr(cfg, 'ssh', None):
        return
    if getattr(sess, '_pipeline_local_templates_ready', False):
        return
    # SASUSER may be locked by another SAS instance or live in OneDrive.
    # Keep existing read paths, but write new GTL/style templates into WORK.
    result = sess.submit('ods path (prepend) work.templat(update);', results='text')
    log = str((result or {}).get('LOG', '') or '')
    if re.search(r'^\s*ERROR(?:\s+\d+[-:]|:)', log, re.M):
        raise RuntimeError('Cannot configure local SAS template store:\n' + log)
    sess._pipeline_local_templates_ready = True

def configure_local_home(sess, home):
    import re
    home = str(home or '').replace('\\', '/')
    if not home or getattr(sess, '_pipeline_local_home', '') == home:
        return
    cfg = getattr(getattr(sess, '_io', None), 'sascfg', None)
    if getattr(cfg, 'iomhost', None) or getattr(cfg, 'ssh', None):
        raise ValueError('--dir4local_sas_home requires a local SAS connection')
    if not os.path.isabs(home) or not os.path.isdir(home):
        raise ValueError('Local SAS home must be an existing absolute directory: ' + home)
    literal = "'" + home.replace("'", "''") + "'"
    setup = ('filename HOME ' + literal + '; options set=HOME ' + literal + ';\n'
             'data _null_; call symputx("_USERHOME",' + literal + ',"G"); '
             'call symputx("PIPELINE_SAS_HOME",' + literal + ',"G"); run;')
    # This setup produces no table. Avoid a complete ODS HTML round trip.
    result = sess.submit(setup, results='text')
    log = str((result or {}).get('LOG', '') or '')
    if re.search(r'^\s*ERROR(?:\s+\d+[-:]|:)', log, re.M):
        raise RuntimeError('Cannot configure local SAS home:\n' + log)
    sess._pipeline_local_home = home


def open_session_with_diagnostics(factory):
    import io
    import logging
    capture = io.StringIO()
    handler = logging.StreamHandler(capture)
    handler.setLevel(logging.ERROR)
    logger = logging.getLogger('saspy')
    logger.addHandler(handler)
    try:
        return factory()
    except Exception as exc:
        detail = capture.getvalue()[-16000:].strip()
        if detail and detail not in str(exc):
            raise RuntimeError(str(exc) + '\nSASPy startup diagnostics:\n' + detail) from exc
        raise
    finally:
        logger.removeHandler(handler)
        handler.close()


def _recv_exact(conn, size):
    chunks = bytearray()
    while len(chunks) < size:
        chunk = conn.recv(size - len(chunks))
        if not chunk:
            raise EOFError('Incomplete RPC header')
        chunks.extend(chunk)
    return bytes(chunks)



def submit_user_code(sess, code):
    import hashlib
    import os
    import tempfile
    import uuid
    raw = code.encode('utf-8')
    threshold = int(os.environ.get('MCP4SAS_STAGE_SOURCE_BYTES', '32768'))
    work = str(getattr(sess, 'workpath', '') or '')
    if threshold <= 0 or len(raw) < threshold or not work:
        return sess.submit(code)
    cfg = getattr(getattr(sess, '_io', None), 'sascfg', None)
    local = cfg is not None and not (getattr(cfg, 'iomhost', None) or getattr(cfg, 'ssh', None))
    token = uuid.uuid4().hex
    ref = 'm' + token[:7]
    digest = hashlib.sha256(raw).hexdigest()
    with tempfile.TemporaryDirectory(prefix='mcp4sas-submit-') as directory:
        source = os.path.join(directory, 'submitted.sas')
        with open(source, 'wb') as handle:
            handle.write(raw)
        if local:
            target = source.replace('\\', '/')
        else:
            target = work.rstrip('/\\') + '/mcp4sas_source_' + token + '.sas'
            uploaded = sess.upload(source, target, overwrite=True)
            if not uploaded or not uploaded.get('Success'):
                raise IOError('Cannot stage large SAS source; user code was not submitted')
        quoted = "'" + target.replace("'", "''") + "'"
        # A short command avoids sending/echoing an entire macro library through
        # IOM's interactive submission channel. Execute once in the same WORK.
        stub = f'''filename {ref} {quoted} encoding='utf-8';
data _null_;
  f=fopen('{ref}','I',1,'B');
  if f<=0 then do; put 'ERROR: MCP4SAS staged source cannot be opened.'; abort cancel; end;
  n=input(compress(finfo(f,'File Size (bytes)'),' ,'),best32.);
  if missing(n) then n=input(compress(finfo(f,'File Size'),' ,'),best32.);
  r=fclose(f);
  if n ne {len(raw)} then do; put 'ERROR: MCP4SAS staged source size mismatch.'; abort cancel; end;
run;
%include {ref};
'''
        if not local:
            stub += f"filename {ref} {quoted}; data _null_; r=fdelete('{ref}'); run;\n"
        stub += f'filename {ref} clear;\n'
        result = sess.submit(stub)
        result = dict(result or {})
        result['LOG'] = ('NOTE: MCP4SAS staged source bytes=' + str(len(raw)) +
                         ' sha256=' + digest + ' transport=' + ('local-file' if local else 'SASPy-upload') +
                         '\n' + str(result.get('LOG', '') or ''))
        return result

def handle_client(conn, addr):
    try:
        hdr = _recv_exact(conn, 8)
        if not hdr:
            return
        n = int.from_bytes(hdr, 'big')
        if n > 256 * 1024 * 1024:
            raise ValueError('RPC frame exceeds 256 MiB')
        data = b''
        while len(data) < n:
            chunk = conn.recv(n - len(data))
            if not chunk:
                break
            data += chunk
        req = json.loads(data.decode('utf-8'))
        import hmac
        if not hmac.compare_digest(str(req.get('_token', '')), os.environ['MCP4SAS_PYTHON_RPC_TOKEN']):
            raise PermissionError('Invalid Python backend token')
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
        if cmd == 'close':
            with lock:
                sess = sessions.pop(session_id, None)
                if sess is not None:
                    sess.endsas()
                session_macros_loaded.pop(session_id, None)
                session_macro_bootstrap_warning.pop(session_id, None)
                session_macro_bootstrap_meta.pop(session_id, None)
            resp = {'status': 'ok', 'msg': 'closed'}
        elif cmd == 'ping':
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
                    progress=lambda direction,path,total: transfer_progress(conn,direction,path,total)
                value=transfer_many(sess,payload,session_home(sess),lambda p:run_fileinfo(sess,p),progress)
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
            handle_client(conn, addr)  # Preserve the SAS COM owning thread.
if __name__ == '__main__':
    server_loop()
