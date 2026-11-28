#!/bin/sh
# Builds the one-file installer from src/ and HomeAgent.ps1. Run after changing HomeAgent.ps1.
cd "$(dirname "$0")"
awk 'FNR==NR { agent = agent $0 "\n"; next } /@@AGENT@@/ { printf "%s", agent; next } { print }' HomeAgent.ps1 src/installer-body.ps1 > /tmp/body-with-agent.ps1
cat src/installer-head.bat /tmp/body-with-agent.ps1 | sed 's/\r$//; s/$/\r/' > HomeControl-PC-Helper-Install.bat
echo "built HomeControl-PC-Helper-Install.bat ($(wc -c < HomeControl-PC-Helper-Install.bat) bytes)"
