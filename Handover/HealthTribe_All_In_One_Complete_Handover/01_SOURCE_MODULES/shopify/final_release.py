#!/usr/bin/env python3
"""Verify and package the complete Health Tribe v1.1 handover from local source.
Preview by default. --build runs the explicit regression allowlist in a fresh
source-only temporary directory, then publishes an archive only on acceptance.
No credentials, project databases, live mutation scripts, backups or .venv copied.
"""
import argparse
import ast
import hashlib
import importlib.metadata
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from datetime import datetime,timezone
import zipfile

EXPECTED=364
MANIFEST='final_docs/FINAL_SOURCE_MANIFEST.json'


def digest(data): return hashlib.sha256(data).hexdigest()


def checked_path(root,name):
    p=root/name
    if not p.resolve().is_relative_to(root) or any(q.is_symlink() for q in [p,*p.parents] if q!=root and q.is_relative_to(root)):
        raise RuntimeError('Unsafe source path: '+name)
    return p


def manifest(root):
    raw=checked_path(root,MANIFEST).read_bytes(); m=json.loads(raw)
    if m.get('version')!='1.1.0' or m.get('expected_tests')!=EXPECTED or not isinstance(m.get('files'),dict):
        raise RuntimeError('Release manifest invalid')
    return m['files'],raw


def verified_files(root):
    files,raw=manifest(root); result={}
    # The manifest is a generated allowlist, not a recursive filesystem scan.
    for name,h in sorted(files.items()):
        if not isinstance(name,str) or not re.fullmatch(r'[A-Za-z0-9_./-]+',name) or '..' in Path(name).parts or name.startswith('/'):
            raise RuntimeError('Invalid manifest path')
        if not (name.startswith('connector/') or name.startswith('phase2a_docs/') or name.startswith('phase2b_docs/') or name.startswith('phase2c_docs/') or name.startswith('phase3a_docs/') or name.startswith('phase4_docs/') or name.startswith('final_docs/') or name in ('final_release.py','final_live_read.py','run_regression.py','inventory_event_processor.py','webhook_receiver.py') or re.fullmatch(r'test_[a-z0-9_]+\.py',name)):
            raise RuntimeError('Unapproved package entry: '+name)
        path=checked_path(root,name)
        if not path.is_file(): raise RuntimeError('Missing protected source: '+name)
        data=path.read_bytes()
        if digest(data)!=h: raise RuntimeError('Protected source differs: '+name)
        if name.endswith('.py'):
            ast.parse(data.decode('utf-8'),filename=name,feature_version=(3,9))
        result[name]=data
    return result,raw


def runtime_versions():
    packages={}
    for name in ('fastapi','starlette','httpx','pydantic','cryptography','pytest','anyio','typing_extensions','uvicorn'):
        try: packages[name]=importlib.metadata.version(name)
        except importlib.metadata.PackageNotFoundError: pass
    return {'python':sys.version.split()[0],'packages':packages}


def build(root,output,files,manifest_raw):
    if sys.version_info[:2]!=(3,9): raise RuntimeError('Use the validated Python 3.9 virtual environment')
    if output.exists(): raise RuntimeError('Output already exists; choose a different --output path')
    if output.suffix!='.zip': raise RuntimeError('Output must be a .zip file')
    with tempfile.TemporaryDirectory(prefix='ht-final-release-') as td:
        stage=Path(td).resolve()
        for name,data in files.items():
            p=stage/name; p.parent.mkdir(parents=True,exist_ok=True); p.write_bytes(data)
        (stage/MANIFEST).write_bytes(manifest_raw)
        evidence=stage/'final_docs'/'mac_evidence'
        # No inherited PYTHONPATH, provider credentials or pytest option overrides.
        env={k:v for k,v in os.environ.items() if k in ('PATH','HOME','TMPDIR','TMP','TEMP','LANG','LC_ALL','SYSTEMROOT')}
        env.update(PYTHONNOUSERSITE='1',PYTEST_DISABLE_PLUGIN_AUTOLOAD='1',HT_FINAL_EVIDENCE_DIR=str(evidence))
        print('Running the full explicit regression allowlist in an isolated source-only copy...',flush=True)
        cmd=[sys.executable,str(stage/'run_regression.py')]
        proc=subprocess.run(cmd,cwd=stage,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=300)
        print(proc.stdout,end='' if proc.stdout.endswith('\n') else '\n')
        # Refuse to package missing, skipped, xfailed or unexpectedly changed tests.
        matches=re.findall(r'(?m)^\s*(?:=+\s*)?(\d+) passed(?: in [0-9.]+s)?\s*(?:=+)?\s*$',proc.stdout)
        if proc.returncode or not matches or int(matches[-1])!=EXPECTED:
            raise RuntimeError('Full acceptance gate failed; release archive not created')
        if not (evidence/'OPENAPI_ADMIN.json').is_file() or not (evidence/'OPENAPI_WEBHOOK.json').is_file(): raise RuntimeError('Acceptance evidence missing')
        # Verify staged source is identical after the tests. Only the explicitly
        # generated evidence directory is added; pytest caches and DBs excluded.
        for name,data in files.items():
            if (stage/name).read_bytes()!=data: raise RuntimeError('Staged source changed during tests: '+name)
        current,current_manifest=verified_files(root)
        if current!=files or current_manifest!=manifest_raw: raise RuntimeError('Local source changed during acceptance; retry')
        summary={'release':'1.1.0','status':'LOCAL_OFFLINE_ACCEPTED','full_regression_passed':EXPECTED,'new_final_stage_tests':9,'baseline_user_reported':355,'http_endpoints':51,'runtime':runtime_versions(),'created_at':datetime.now(timezone.utc).isoformat(),'live_shopify_read':'NOT_RUN_BY_RELEASE_BUILDER','live_mutation':'NOT_AUTHORISED_OR_RUN','production_ready':False,'note':'See final_docs/KNOWN_LIMITATIONS.md and PRODUCTION_READINESS.md.'}
        archive={**files,MANIFEST:manifest_raw,'final_docs/MAC_ACCEPTANCE_REPORT.json':json.dumps(summary,indent=2).encode(),'final_docs/MAC_REGRESSION_OUTPUT.txt':proc.stdout.encode()}
        for p in sorted(evidence.glob('*.json')):
            if p.is_symlink() or not p.is_file(): raise RuntimeError('Invalid acceptance evidence')
            archive[str(p.relative_to(stage))]=p.read_bytes()
        archive['PACKAGE_SHA256_MANIFEST.json']=json.dumps({k:digest(v) for k,v in sorted(archive.items())},indent=2).encode()
        output.parent.mkdir(parents=True,exist_ok=True)
        # Exclusive output creation: never overwrite an existing archive.
        created=False
        try:
            with output.open('xb') as f:
                created=True
                with zipfile.ZipFile(f,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z:
                    for name,data in sorted(archive.items()): z.writestr(name,data)
            with zipfile.ZipFile(output) as z:
                if z.testzip() is not None or set(z.namelist())!=set(archive): raise RuntimeError('Archive integrity failure')
                if any(digest(z.read(name))!=digest(data) for name,data in archive.items()): raise RuntimeError('Archive checksum mismatch')
        except BaseException:
            if created: output.unlink(missing_ok=True)
            raise
        print('Release archive:',output)
        print('SHA256:',digest(output.read_bytes()))
        print('Offline acceptance complete; production approval remains pending.')


def main():
    ap=argparse.ArgumentParser(description=__doc__); ap.add_argument('--build',action='store_true'); ap.add_argument('--output',type=Path,default=Path.home()/'Downloads'/'Health_Tribe_Integration_v1.1_source.zip'); args=ap.parse_args()
    root=Path(__file__).resolve().parent
    files,raw=verified_files(root)
    print('Verified source files:',len(files))
    print('Release: v1.1.0 | Python 3.9 | 51 HTTP endpoints | Expected tests:',EXPECTED)
    print('Excluded: credentials, Keychain bootstrap, databases, unsafe live scripts, virtualenv, backups.')
    if args.build: build(root,args.output.expanduser().resolve(),files,raw)
    else: print('Preview only. Use --build to run acceptance and create the ZIP.')

if __name__=='__main__':
    try: main()
    except Exception as e: raise SystemExit(str(e))
