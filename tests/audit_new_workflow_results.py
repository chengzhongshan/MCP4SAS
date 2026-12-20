"""Recheck saved SAS evidence and publish a compact, hash-linked test manifest."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET
from run_new_workflows import verify,ROOT

def sha(file):return hashlib.sha256(file.read_bytes()).hexdigest()
def display_path(file):
    return file.relative_to(ROOT).as_posix() if file.is_relative_to(ROOT) else file.as_posix()

def select_attempts(directories, with_retries):
    """A later submission can replace an entire batch on the same runner and target."""
    seen={}; selected=[]
    for directory in reversed(directories):
        directory=directory.resolve()
        run=json.loads((directory/'results.json').read_text(encoding='utf-8'))
        key=(run['collection'],run['runtime'],run.get('target','unknown'))
        ids=[case['id'] for case in run['cases']]
        if not ids or len(ids)!=len(set(ids)):
            raise ValueError(f'Empty or duplicate case IDs in {directory}')
        labels=[batch['label'] for batch in run['batches']]
        if len(labels)!=len(set(labels)) or set(labels)!={case['batch'] for case in run['cases']}:
            raise ValueError(f'Missing or duplicate batch evidence in {directory}')
        if any(not re.fullmatch(r'[VW]\d{4}_[VW]\d{4}',label) for label in labels):
            raise ValueError(f'Invalid batch name in {directory}')
        later=seen.setdefault(key,set()) if with_retries else set()
        replaced=set()
        for label in labels:
            group={case['id'] for case in run['cases'] if case['batch']==label}
            if group & later:
                if not group.issubset(later):
                    raise ValueError(f'Rerun every case in {label} together')
                replaced.add(label)
        later.update(ids)
        run['cases']=[case for case in run['cases'] if case['batch'] not in replaced]
        run['batches']=[batch for batch in run['batches'] if batch['label'] not in replaced]
        selected.append((directory,run,sorted(replaced)))
    return reversed(selected)

def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('runs',type=Path,nargs='+')
    p.add_argument('--with-retries',action='store_true',help='Provide runs oldest first. Use the last attempt of each whole batch and require all 500 cases per collection, target and runner.')
    p.add_argument('--output',type=Path,default=ROOT/'docs/NEW_WORKFLOW_EXECUTION_MANIFEST.json')
    args=p.parse_args();runs=[];failures=[];missing={}
    for directory,run,replaced in select_attempts(args.runs,args.with_retries):
        result_file=directory/'results.json'
        source=ROOT/'tests'/run['collection'];manifest=json.loads((source/'manifest.json').read_text(encoding='utf-8'))
        lookup={c['id']:c for c in manifest['cases']};cases=[];files=[]
        for key,step in run.get('housekeeping',{}).items():
            if step.get('exit_code')!=0:failures.append(directory.name+': '+key+' failed')
        if 'close' not in run.get('housekeeping',{}):failures.append(directory.name+': no recorded session close')
        key=(run['collection'],run['runtime'],run.get('target','unknown'))
        ids={c['id'] for c in run['cases']}
        if len(lookup)!=500 or ids-set(lookup):raise ValueError('Unknown IDs or unexpected collection size')
        if args.with_retries:missing.setdefault(key,set(lookup)).difference_update(ids)
        elif ids!=set(lookup):failures.append(str(directory)+': incomplete selection')
        for c in run['cases']:
            expected=lookup[c['id']];file=directory/'tables'/(c['id']+'.csv')
            issues,checks=verify(expected,file)
            if (not c['passed'] or c['source_sha256']!=expected['sha256']
                    or sha(source/expected['file'])!=expected['sha256']):issues.append('Original source/result status mismatch')
            if issues:failures.append(dict(run=directory.name,id=c['id'],issues=issues))
            cases.append(dict(id=c['id'],family=c['family'],verified=not issues,metrics=checks,
                source_sha256=expected['sha256'],csv_sha256=sha(file) if file.is_file() else None))
            for name in expected.get('assets',[]):
                graphic=directory/'tables'/name
                try:
                    root=ET.parse(graphic).getroot()
                    if not root.tag.endswith('svg') or len(list(root.iter()))<10:raise ValueError('Empty SVG')
                    files.append(dict(file=display_path(graphic),sha256=sha(graphic)))
                except (OSError,ET.ParseError,ValueError):failures.append(str(graphic)+': invalid SVG')
        batches=[];warnings=Counter()
        for batch in run['batches']:
            label=batch['label'];log_file=directory/label/'output.html.info.txt';log=log_file.read_text(encoding='utf-8',errors='replace')
            status_file=directory/label/('output.html.run.status.json' if run['runtime']=='python' else 'output.run.status.json')
            status=json.loads(status_file.read_text(encoding='utf-8')) if status_file.is_file() else {}
            if (batch['exit_code'] or batch['errors'] or not batch['status'].get('success')
                    or not status.get('complete') or not status.get('success')
                    or re.search(r'^ERROR(?:\s+\d+-\d+)?\s*:',log,re.M)):
                failures.append(label+': non-success execution')
            for c in run['cases']:
                if c['batch']==label and len(re.findall(r'^NEW_WORKFLOW_DONE='+c['id']+r'\s*$',log,re.M))!=1:failures.append(c['id']+': invalid actual runtime marker')
            for warning in batch['warnings']:warnings[warning]+=1
            batches.append(dict(label=label,submit_seconds=batch['submit_seconds'],download_seconds=batch['download_seconds'],
                input_sha256=sha(directory/(label+'.sas')),log_sha256=sha(log_file),sas_errors=len(batch['errors']),warning_count=len(batch['warnings'])))
        for operation in ('owned_upload_cleanup','session_close'):
            target=directory/operation
            status_file=target/('output.html.run.status.json' if run['runtime']=='python' else 'output.run.status.json')
            if status_file.is_file():
                status=json.loads(status_file.read_text())
                if not status.get('success') or not status.get('complete'):failures.append(directory.name+': '+operation+' failed')
        runs.append(dict(directory=display_path(directory),collection=run['collection'],runtime=run['runtime'],target=run.get('target','unknown'),superseded_batches=replaced,
            cases=len(cases),verified=sum(c['verified'] for c in cases),metrics=sum(c['metrics'] for c in cases),
            submissions=len(batches),results_sha256=sha(result_file),manifest_sha256=sha(source/'manifest.json'),
            elapsed_seconds=run['elapsed_seconds'],warnings=dict(warnings),batches=batches,case_results=cases,svg_assets=files))
    for key,ids in missing.items():
        if ids:failures.append('/'.join(key)+f': {len(ids)} cases missing')
    count=len({(run['collection'],c['id']) for run in runs for c in run['case_results']})
    report=dict(schema=1,scope=f'{count} distinct synthetic workflow cases across {len(runs)} runs. Each run lists its runner and SAS target.',
        runs=runs,failures=failures)
    args.output.write_text(json.dumps(report,indent=2)+'\n',encoding='utf-8',newline='\n')
    print(json.dumps(dict(runs=len(runs),evaluations=sum(r['cases'] for r in runs),verified=sum(r['verified'] for r in runs),failures=failures)))
    return bool(failures)

if __name__=='__main__':raise SystemExit(main())
