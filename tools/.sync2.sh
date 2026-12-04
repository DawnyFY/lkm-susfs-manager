#!/bin/bash
cd /mnt/d/aimod/ksu-audit/release-repo || exit 1
python3 tools/sync_notes_numbers.py . | tail -2
python3 tools/update_artifact_triple.py | tail -1
echo "== 门禁"
for g in check_zip check_release_manifest check_release_notes check_no_crlf check_multiline_literals check_update_json; do
  printf '  %-26s ' "$g"; python3 tools/$g.py >/tmp/g.log 2>&1 && echo OK || { echo FAIL; tail -2 /tmp/g.log; }
done
printf '  %-26s ' license; python3 tools/check_license_compliance.py dist/susfs_allinone-1.3.3.zip >/tmp/l.log 2>&1 && echo OK || { echo FAIL; tail -2 /tmp/l.log; }
