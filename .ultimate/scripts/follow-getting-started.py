#!/usr/bin/env python3
"""follow-getting-started.py CHECKOUT [--fill TEMPLATE]
Follows docs/tutorials/getting-started.md of CHECKOUT from an empty folder: writes each file that it shows, runs each command,
and compares every output with the page. Pinky comes from CHECKOUT's own commit, in place of GitHub. Only the times, the
order of the lines under "What each cost" and how Ruby 3.3 prints a hash may differ. --fill writes the page from a template, with real outputs.
Exit code 1 when anything differs. Uses the ruby, bundle, git and z3 on PATH."""
import os,pty,re,select,shutil,subprocess,sys,tempfile,time
root=os.path.abspath(sys.argv[1]); path=root+'/docs/tutorials/getting-started.md'
fill=len(sys.argv)>2; page=open(sys.argv[3] if fill else path).read()
tmp=os.path.realpath(tempfile.mkdtemp(prefix='pinky-follow-')); bad=0
env={k:v for k,v in os.environ.items() if not k.startswith(('BUNDLE','RUBY','GIT_','GEM'))}
subprocess.run(['git','clone','-q','--bare',root,tmp+'/pinky.git'],check=True)
head=subprocess.check_output(['git','-C',root,'rev-parse','HEAD'],text=True).strip()
subprocess.run(['git','-C',tmp+'/pinky.git','update-ref','refs/heads/main',head],check=True)
env.update(BUNDLE_PATH=tmp+'/gems',BUNDLE_USER_HOME=tmp+'/bundle',BUNDLE_APP_CONFIG=tmp+'/config',NO_COLOR='1',GIT_CONFIG_COUNT='1',
  GIT_CONFIG_KEY_0=f'url.file://{tmp}/pinky.git.insteadOf',GIT_CONFIG_VALUE_0='https://github.com/sophiedeziel/pinky.git')
cwd=tmp+'/work'; os.mkdir(cwd)
def console(lines):
    pid,fd=pty.fork()
    if pid==0: os.chdir(cwd); os.execvpe('bundle',['bundle','exec','pnk','console'],{**env,'TERM':'dumb','IRBRC':'/dev/null'})
    out=b''
    def until(pat):
        nonlocal out
        end=time.time()+60
        while time.time()<end and not re.search(pat,out):
            if select.select([fd],[],[],0.2)[0]:
                try: out+=os.read(fd,4096)
                except OSError: return
    for n,l in enumerate(lines,1):
        until(rb'main\):%03d> '%n)
        try: os.write(fd,l.encode()+b'\n')
        except OSError: break  # it ended early: what it printed shows why
    until(rb'> exit\r?\n'); code=os.waitstatus_to_exitcode(os.waitpid(pid,0)[1]); os.close(fd)
    t=re.sub(r'\x1b\[[0-9;?]*[a-zA-Z]','',out.decode()).replace('\r','')
    return '\n'.join(l.rstrip() for l in t.strip().split('\n')), code
def loose(t):  # times, and the order of the lines of one cost table
    t=re.sub(r':(\w+)=>',r'\1: ',re.sub(r'\d+\.\d s','_ s',t)); o=[]; run=[]
    for l in t.split('\n')+['']:
        if re.match(r'  \S+ +\d+ calls ',l): run.append(l)
        else: o+=sorted(run)+[l]; run=[]
    return '\n'.join(o).strip()
def same(name,want,got):
    global bad
    ok=loose(want)==loose(got); bad+=not ok
    print('ok      ' if ok else 'DIFFERS ',name)
    if not ok: print('--- page\n'+want+'\n--- real\n'+got)
last=''; name=''; out=''; pos=0; used={}
CON=['list = Lists.start(limit: 2).value[:list_id]','Lists.add_task(list_id: list)','Lists.add_task(list_id: list)','Lists.change_limit(list_id: list, limit: 1)','exit']
for m in re.finditer(r'^```(\w+)\n(.*?)^```\n',page,re.S|re.M):
    kind,body=m.groups(); before=page[pos:m.start()]; pos=m.end()
    if kind=='sh':
        cmd=body.strip(); name=cmd
        if cmd.startswith('cd '): cwd=os.path.join(cwd,cmd[3:]); print('ran     ',cmd); continue
        if cmd.endswith('pnk console'):
            typed=re.search(r'```text\n(.*?)```',page[pos:],re.S).group(1); lines=re.findall(r'^irb\(main\):\d+> (.*)$',typed,re.M) or CON
            out,code=console(lines)
        else:
            r=subprocess.run(cmd,shell=True,cwd=cwd,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True); out,code=r.stdout.strip(),r.returncode
        print('ran     ',cmd,f'(exit {code})')
        if code and '1 problem' not in out: print(out); bad+=1
    elif kind=='ruby':
        where=re.findall(r'`((?:app/[\w/]+|app)\.rb|Gemfile)`',before)
        if not where: print('NO FILE  for',body.split('\n')[0]); bad+=1; continue
        f=os.path.join(cwd,where[0])
        if where[0]=='app.rb': same('app.rb is as the page shows, without its comments',body.strip(),re.sub(r'\n{3,}','\n\n',re.sub(r'^#.*\n','',open(f).read(),flags=re.M)).strip()); continue
        open(f,'w').write(body); print('wrote   ',where[0])
    elif kind=='text':
        want=body.strip()
        if 'If Z3 is missing' in before: z=want; continue
        if 'The output ends with' in before: want,got=want,out.strip().split('\n')[-1]
        else: got=out
        if not got: print('EMPTY    output of',name); bad+=1
        if fill and want.startswith('@@'): used[want]=got; continue
        same('output of '+name,want,got)
# Z3 missing: the same command, with a PATH that has everything but z3.
b=tmp+'/bin'; os.mkdir(b)
for d in env['PATH'].split(':'):
    if os.path.isdir(d):
        for p in os.listdir(d):
            if p!='z3' and not os.path.lexists(b+'/'+p): os.symlink(d+'/'+p,b+'/'+p)
r=subprocess.run('bundle exec pnk check',shell=True,cwd=cwd,env={**env,'PATH':b},stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
if fill: used[z]=r.stdout.strip()
else: same(f'Z3 missing (exit {r.returncode})',z,r.stdout.strip()); bad+=r.returncode!=2
if fill:
    for k,v in used.items(): page=page.replace(k,v)
    open(path,'w').write(page); print('filled',len(used))
print('files:',' '.join(sorted(os.path.relpath(os.path.join(d,f),cwd) for d,_,fs in os.walk(cwd) for f in fs if '/contracts' in d or '/sig' in d)))
shutil.rmtree(tmp)
print(f'RESULT {"FAIL: %d differ" % bad if bad else "PASS"} at {head[:7]}'); sys.exit(1 if bad else 0)
