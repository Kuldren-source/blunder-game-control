#!/usr/bin/env bash
# Builds out/BlunderGameControl-Setup.exe. Needs Windows and Inno Setup 6.
set -e
v=$(grep -oE '"version": *"[^"]+"' Panel/about.json | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')
iscc="/c/Program Files (x86)/Inno Setup 6/ISCC.exe"
[ -f "$iscc" ] || choco install innosetup --no-progress -y
"$iscc" //Qp "//DVersion=$v" installer/setup.iss
ls -la out
