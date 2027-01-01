#!/usr/bin/env python3
"""follow-working-from-a-spec.py CHECKOUT [--offline] [--keep] [--fill TEMPLATE]
The twin of follow-getting-started.py, for docs/how-to/work-from-a-spec.md of CHECKOUT. It starts from a copy of
examples/getting-started/, writes each file that the page shows, runs each command, and compares every output with the
page. Pinky comes from CHECKOUT's own commit, in place of GitHub.
- A ```sh block is run. A ```text block right after it is its output (with "The output ends with:" before it, its last line).
  Any other ```text block, such as CODEOWNERS, is only shown.
- A ```ruby, ```bash, ```yaml, ```tla or ```cfg block is written to the last file that the text before it names in backticks. A
  ```tla block that isn't a whole module changes the definitions of that name, and adds the others. After
  <!-- compare -->, the block is compared with the file instead.
Only the times, the commit ids and the order of the lines under "What each cost" may differ. --offline installs the gems that are on the
machine already, with bundle install --local, as check-pr.sh needs. --fill writes the page from a template, whose @@name
blocks get the real outputs. --keep leaves the app's folder, to look at. Exit code 1 when anything differs. Uses the ruby, bundle, git, z3 and Java (JAVA_HOME) on PATH."""
import os,re,shutil,subprocess,sys,tempfile,time
args=sys.argv[1:]; root=os.path.abspath(args.pop(0)); offline='--offline' in args
path=root+'/docs/how-to/work-from-a-spec.md'
fill=args[args.index('--fill')+1] if '--fill' in args else None
page=open(fill or path).read(); start=time.time()
tmp=os.path.realpath(tempfile.mkdtemp(prefix='pinky-follow-spec-')); bad=0
env={k:v for k,v in os.environ.items() if not k.startswith(('BUNDLE','RUBY','GIT_','GEM'))}
subprocess.run(['git','clone','-q','--bare','--shared',root,tmp+'/pinky.git'],check=True)  # shared: nothing is copied
head=subprocess.check_output(['git','-C',root,'rev-parse','HEAD'],text=True).strip()
subprocess.run(['git','-C',tmp+'/pinky.git','update-ref','refs/heads/main',head],check=True)
config={f'url.file://{tmp}/pinky.git.insteadOf':'https://github.com/sophiedeziel/pinky.git','user.name':'Follower',
        'user.email':'follower@localhost','init.defaultBranch':'main'}
env.update(NO_COLOR='1',GIT_CONFIG_COUNT=str(len(config)),BUNDLE_USER_HOME=tmp+'/bundle',BUNDLE_APP_CONFIG=tmp+'/config')
for i,(k,v) in enumerate(config.items()): env[f'GIT_CONFIG_KEY_{i}']=k; env[f'GIT_CONFIG_VALUE_{i}']=v
if not offline: env['BUNDLE_PATH']=tmp+'/gems'
cwd=tmp+'/work'
shutil.copytree(root+'/examples/getting-started',cwd,ignore=shutil.ignore_patterns('Gemfile','Gemfile.lock','contracts','sig','.bundle'))
def loose(t):  # times, commit ids, and the order of the lines of one cost table
    t=re.sub(r'\([0-9a-f]{7,}\)','(_)',re.sub(r'\d+\.\d s','_ s',t)); o=[]; run=[]
    for l in t.split('\n')+['']:
        if re.match(r'  \S+ +\d+ calls ',l): run.append(l)
        else: o+=sorted(run)+[l]; run=[]
    return '\n'.join(o).strip()
def same(name,want,got):
    global bad
    ok=loose(want)==loose(got); bad+=not ok
    print('ok      ' if ok else 'DIFFERS ',name)
    if not ok: print('--- page\n'+want+'\n--- real\n'+got)
def chunks(text): return [c for c in re.split(r'\n\s*\n',text.strip('\n')) if c.strip()]
def defined(chunk):  # the name that a chunk defines, after its comments
    m=re.search(r'^(\w+)(?:\(.*?\))? ==',chunk,re.M); return m and m.group(1)
def merge(old,new):  # each chunk of new replaces the one that defines the same name, or goes after the last one placed
    have=chunks(old.split('\n====')[0]); last=None
    for c in chunks(new):
        name=defined(c); at=next((i for i,h in enumerate(have) if name and defined(h)==name),None)
        if at is None and c in have: at=have.index(c)
        if at is not None: have[at]=c
        else:
            at=last+1 if last is not None else next(i for i,h in enumerate(have) if defined(h)=='Operations'); have.insert(at,c)
        last=at
    return '\n\n'.join(have)+'\n====\n'
FILE=r'`((?:[\w./-]+/)?(?:[\w-]+\.(?:rb|tla|cfg)|Gemfile|pinky\.yml|script/\w+))`'
last=None; name=''; out=''; pos=0; used={}
for m in re.finditer(r'^(<!-- compare -->\n)?```(\w+)\n(.*?)^```\n',page,re.S|re.M):
    compare,kind,body=m.groups(); before=page[pos:m.start()]; pos=m.end(); follows=last=='sh' and not before.strip(' \n').replace('The output ends with:','').strip()
    last=kind
    if kind=='sh':
        cmd=body.strip(); name=cmd
        if offline and cmd=='bundle install': cmd='bundle install --local'
        took=time.time(); r=subprocess.run(cmd,shell=True,cwd=cwd,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True); out,code=r.stdout.strip(),r.returncode
        print('ran     ',name,f'(exit {code}, {time.time()-took:.1f} s)')
        shown=re.match(r'\s*(The output ends with:\s*)?```text\n',page[pos:])
        if code and not shown: print(out); bad+=1
        continue
    if kind=='text':
        if not follows: print('shown   ',body.split('\n')[0]); continue
        want=body.strip(); got=out.strip().split('\n')[-1] if 'The output ends with' in before else out
        if not got: print('EMPTY    output of',name); bad+=1
        if fill and want.startswith('@@'): used[want]=got; continue
        same('output of '+name,want,got); continue
    files=re.findall(FILE,before)
    if not files: print('NO FILE  for',body.split('\n')[0]); bad+=1; continue
    f=os.path.join(cwd,files[-1]); os.makedirs(os.path.dirname(f),exist_ok=True)
    if compare:
        got=open(f).read().strip()
        if fill and body.strip().startswith('@@'): used[body.strip()]=got; continue
        same(files[-1]+' is as the page shows',body.strip(),got); continue
    if kind=='tla' and not body.startswith('---- MODULE'): body=merge(open(f).read(),body)
    open(f,'w').write(body); print('wrote   ',files[-1])
    if kind=='bash': os.chmod(f,0o755)
if fill:
    for k,v in used.items(): page=page.replace(k,v)
    open(path,'w').write(page); print('filled',len(used))
if '--keep' in args: print('kept   ',cwd)
else: shutil.rmtree(tmp)
print(f'It took {round(time.time()-start)} s.')
print(f'RESULT {"FAIL: %d differ" % bad if bad else "PASS"} at {head[:7]}'); sys.exit(1 if bad else 0)
