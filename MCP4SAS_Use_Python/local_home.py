"""Expand local HOME literals without rewriting comments or inline data."""
import hashlib
import os
from pathlib import Path
import re

from .source_analysis import analyze_source

def windows_macro_policy(profile, requested=None):
    requested = os.environ.get('SAS_LOCAL_MACRO_DIR', '') if requested is None else requested
    autoload = os.environ.get('SAS_ODA_AUTOLOAD_MACROS', '0').lower() in ('1', 'true', 'yes', 'on')
    if profile.lower() not in ('winlocal', 'winlocal_com') or not requested:
        return '', autoload
    if os.name == 'nt':
        match = re.match(r'^/(?:cygdrive|mnt)/([a-zA-Z])/(.*)$', requested)
        if match:
            requested = f'{match[1].upper()}:/{match[2]}'
    try:
        directory = Path(requested).resolve()
        with os.scandir(directory) as members:
            if any(entry.name.lower().endswith('.sas') and entry.is_file()
                   and os.access(entry.path, os.R_OK) for entry in members):
                return directory.as_posix(), False
    except (OSError, ValueError):
        pass
    return '', True

def windows_autocall_code(directory):
    marker = '_mgx_sasautos_' + hashlib.sha256(directory.encode()).hexdigest()[:12]
    literal = directory.replace("'", "''")
    return f"""%macro _mgx_add_autocall;
    %if not %symexist({marker}) %then %do;
        options insert=(sasautos='{literal}');
        %global {marker};
        %let {marker}=1;
    %end;
%mend;
%_mgx_add_autocall;
options mautosource mrecall;
"""

def expand_code_paths(code, home):
    if not home or '~' not in code:
        return code
    analysis = analyze_source(code)
    for span in sorted(analysis['single_quotes']+analysis['double_quotes'],key=lambda x:x['start'],reverse=True):
        literal = code[span['start']:span['end']]
        quote,body = literal[0],literal[1:-1]
        if body == '~' or body.startswith(('~/','~\\')):
            before = analysis['masked'][:span['start']]
            if re.search(r'\b(?:separated\s+by|dlm(?:str)?\s*=|catx\s*\()\s*\Z', before, re.I):
                continue
            prefix = home.replace(quote,quote+quote) if quote == "'" else '%superq(PIPELINE_SAS_HOME)'
            code = code[:span['start']]+quote+prefix+body[1:]+quote+code[span['end']:]
    return code
