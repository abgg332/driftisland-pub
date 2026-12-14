#!/bin/bash
cd /tmp/work81
export GITHUB_TOKEN=$(cat .gh_token)
export GH_TOKEN=$(cat .gh_token)
echo 49265614528 > run
for i in $(seq 1 45); do
  out=$(python3 ci87.py status 2>&1)
  echo "[check $i] $out"
  echo "$out" | grep -q "completed success" && break
  echo "$out" | grep -q "completed failure" && { echo "BUILD FAILED"; exit 1; }
  sleep 20
done
RUN=$(cat run)
rm -rf dl87
gh run download "$RUN" -R abgg332/driftisland-pub -D /tmp/work81/dl87 2>&1 | tail -3
ls -la /tmp/work81/dl87/*/*.deb
