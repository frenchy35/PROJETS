#!/usr/bin/env python3
"""Patch make_squashfs in creator.py: add retry on fsck.ext4 failure"""
import re

with open('/usr/lib/python3.6/site-packages/pylorax/creator.py', 'r') as f:
    content = f.read()

old_orig = '''rc = execWithRedirect("/usr/sbin/fsck.ext4", ["-y", "-f", "-E", "discard", disk_img])
    if rc != 0:
        log.error("Problem zeroing free blocks of %s", disk_img)
        return False'''

old_warn = '''rc = execWithRedirect("/usr/sbin/fsck.ext4", ["-y", "-f", "-E", "discard", disk_img])
    if rc != 0:
        log.warning("Problem zeroing free blocks of %s, continuing anyway", disk_img)'''

new_retry = '''rc = execWithRedirect("/usr/sbin/fsck.ext4", ["-y", "-f", "-E", "discard", disk_img])
    if rc != 0:
        log.warning("Problem zeroing free blocks of %s, retrying after 5s delay", disk_img)
        time.sleep(5)
        rc = execWithRedirect("/usr/sbin/fsck.ext4", ["-y", "-f", "-E", "discard", disk_img])
    if rc != 0:
        log.error("Problem zeroing free blocks of %s", disk_img)
        return False'''

count = 0
for old in [old_orig, old_warn]:
    n = content.count(old)
    if n > 0:
        content = content.replace(old, new_retry)
        count += n

if count == 0:
    print("No matching fsck block found")
else:
    # Add time import if not present
    if 'import time\n' not in content[:3000]:
        content = content.replace('import shutil\n', 'import shutil\nimport time\n')
        print("Added time import")

    with open('/usr/lib/python3.6/site-packages/pylorax/creator.py', 'w') as f:
        f.write(content)
    print(f"Patched {count} fsck occurrences")
