import os,urllib.request,pathlib,zipfile,time
TOK=open('/tmp/work81/.gh_token').read().strip()
for name,aid in [('rh',16871446580),('rl',16871136744)]:
    url=f'https://api.github.com/repos/abgg332/driftisland-pub/actions/artifacts/{aid}/zip'
    out=pathlib.Path(f'/tmp/work81/{name}333.zip')
    for attempt in range(5):
        try:
            req=urllib.request.Request(url,headers={'Authorization':'Bearer '+TOK,'Accept':'application/vnd.github+json','User-Agent':'x'})
            with urllib.request.urlopen(req,timeout=180) as r, open(out,'wb') as f:
                while True:
                    b=r.read(1<<20)
                    if not b: break
                    f.write(b)
            print(name,'downloaded',out.stat().st_size,flush=True)
            with zipfile.ZipFile(out) as z:
                for n in z.namelist():
                    if n.endswith('.deb'):
                        p=pathlib.Path('/workspace')/n; p.write_bytes(z.read(n)); print('saved',p,p.stat().st_size,flush=True)
            break
        except Exception as e:
            print(name,'attempt',attempt,'failed',repr(e),flush=True)
            time.sleep(3)
