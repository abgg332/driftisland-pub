import pathlib,os,json,urllib.request,urllib.error,base64,hashlib,sys,time,zipfile,io
D=pathlib.Path(__file__).parent;S=D;R='https://api.github.com/repos/abgg332/driftisland-pub/'
branch='fix/3.1.56-ios17-fix'
def api(p,data=None,method=None):
 h={'Authorization':'Bearer '+os.environ['GITHUB_TOKEN'],'Accept':'application/vnd.github+json','User-Agent':'Minis'}
 req=urllib.request.Request(R+p,headers=h,data=json.dumps(data).encode() if data is not None else None,method=method)
 with urllib.request.urlopen(req,timeout=90) as r:return json.load(r) if r.status!=204 else None
mode=sys.argv[1]
if mode=='push':
 # 父提交沿用 3.1.55 的成功构建
 parent=api('git/ref/heads/fix/3.1.55-island-spin')['object']['sha']
 assert parent=='db88b579c24fabc1b6089e84e4ccb3f7e0273087',parent
 tree=api('git/commits/'+parent)['tree']['sha'];remote={e['path']:e for e in api('git/trees/'+tree+'?recursive=1')['tree'] if e['type']=='blob'};entries=[]
 for n in ['DILockBackgroundClient351.inc','DIWaveform17.h','DIBackgroundAnimation327.inc','DIIslandBackground324.inc','Tweak.mm','prefs/Controllers.m','control','DIVersion.h','prefs/Info.plist','prefs/Resources/Info.plist','.github/workflows/build.yml']:
  data=(S/n).read_bytes();sha=hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
  if remote.get(n,{}).get('sha')==sha:continue
  blob=api('git/blobs',{'content':base64.b64encode(data).decode(),'encoding':'base64'})
  entries.append({'path':n,'mode':'100644','type':'blob','sha':blob['sha']})
 tr=api('git/trees',{'base_tree':tree,'tree':entries});c=api('git/commits',{'message':'3.1.56: iOS17背景场景类名+波形超时+播放器遮罩回退','tree':tr['sha'],'parents':[parent]})
 (D/'commit').write_text(c['sha'])
 try:
  api('git/refs/heads/'+branch,{'sha':c['sha'],'force':True},'PATCH')
 except urllib.error.HTTPError:
  api('git/refs',{'ref':'refs/heads/'+branch,'sha':c['sha']},'POST')
 print('commit',c['sha'])
elif mode=='status':
 runs=api('actions/runs?head_sha='+(D/'commit').read_text().strip())['workflow_runs']
 for r in runs:
  print(r['id'],r['status'],r['conclusion'])
  (D/'run').write_text(str(r['id']))
  if r['status']=='completed' and r['conclusion']!='success':
   for j in api('actions/runs/'+str(r['id'])+'/jobs')['jobs']:print('job',j['id'],j['conclusion'],[(x['name'],x['conclusion']) for x in j['steps'] if x['conclusion']=='failure'])
elif mode=='logs':
 run=(D/'run').read_text().strip()
 req=urllib.request.Request(R+'actions/runs/'+run+'/logs?fresh='+str(int(time.time())),headers={'Authorization':'Bearer '+os.environ['GITHUB_TOKEN'],'User-Agent':'Minis'})
 with urllib.request.urlopen(req,timeout=120) as r:z=zipfile.ZipFile(io.BytesIO(r.read()))
 for n in z.namelist():
  text=z.read(n).decode(errors='replace')
  (D/'logs').mkdir(exist_ok=True)
  (D/'logs'/n.replace('/','_')).write_text(text)
  for l in text.splitlines():
   if 'error:' in l or '##[error]' in l:print(l)
 print('logs saved')
elif mode=='artifacts':
 run=(D/'run').read_text().strip()
 for a in api('actions/runs/'+run+'/artifacts')['artifacts']:print(a['id'],a['name'])
