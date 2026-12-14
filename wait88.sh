#!/bin/bash
cd /tmp/work81
export GITHUB_TOKEN=$(cat .gh_token)
export GH_TOKEN=$(cat .gh_token)
RUN=49269125575
for i in $(seq 1 45); do
  out=$(python3 - <<PY
import os,json,urllib.request
R='https://api.github.com/repos/abgg332/driftisland-pub/'
h={'Authorization':'Bearer '+os.environ['GITHUB_TOKEN'],'Accept':'application/vnd.github+json','User-Agent':'Minis'}
req=urllib.request.Request(R+'actions/runs/$RUN',headers=h)
with urllib.request.urlopen(req,timeout=60) as r: d=json.load(r)
print(d['status'], d['conclusion'])
PY
)
  echo "[check $i] $out"
  echo "$out" | grep -q "completed success" && break
  echo "$out" | grep -q "completed failure" && { echo "BUILD FAILED"; exit 1; }
  sleep 20
done
rm -rf dl88
gh run download "$RUN" -R abgg332/driftisland-pub -D /tmp/work81/dl88 2>&1 | tail -3
echo "=== files ==="
find /tmp/work81/dl88 -name "*.deb"
