import pathlib,os,json,urllib.request,urllib.error,base64,hashlib,sys,time
# 将 /tmp/di3156/work 的 3.1.59 全量源码推送到 main 分支保存（保留 main 上本地没有的文件）
W=pathlib.Path('/tmp/di3156/work')
R='https://api.github.com/repos/abgg332/driftisland-pub/'
def api(p,data=None,method=None):
 h={'Authorization':'Bearer '+os.environ['GITHUB_TOKEN'],'Accept':'application/vnd.github+json','User-Agent':'Minis'}
 req=urllib.request.Request(R+p,headers=h,data=json.dumps(data).encode() if data is not None else None,method=method)
 with urllib.request.urlopen(req,timeout=120) as r:return json.load(r) if r.status!=204 else None
SKIP={'dl59','verify59','logs','run','commit','ci59.py','ci.py','download.py','.git'}
parent=api('git/ref/heads/main')['object']['sha']
tree=api('git/commits/'+parent)['tree']['sha']
remote={e['path']:e for e in api('git/trees/'+tree+'?recursive=1')['tree'] if e['type']=='blob'}
entries=[];changed=0;same=0
for root,dirs,files in os.walk(W):
 dirs[:]=[d for d in dirs if d not in SKIP]
 for f in sorted(files):
  p=os.path.relpath(os.path.join(root,f),W)
  if p in SKIP:continue
  data=(W/p).read_bytes()
  sha=hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
  if remote.get(p,{}).get('sha')==sha: same+=1;continue
  blob=api('git/blobs',{'content':base64.b64encode(data).decode(),'encoding':'base64'})
  entries.append({'path':p,'mode':'100644','type':'blob','sha':blob['sha']});changed+=1
print('changed:',changed,'unchanged:',same)
assert changed,'nothing to push'
tr=api('git/trees',{'base_tree':tree,'tree':entries})
c=api('git/commits',{'message':'源码快照 3.1.59: iOS17能量链路修复(FM sourceBeatEnergy峰值语义+kick桥去门禁) - 问题仍未解决,见 变更说明-3.1.59.md','tree':tr['sha'],'parents':[parent]})
try:
 api('git/refs/heads/main',{'sha':c['sha'],'force':False},'PATCH')
 print('main updated ->',c['sha'])
except urllib.error.HTTPError as e:
 print('fast-forward rejected:',e);sys.exit(1)
