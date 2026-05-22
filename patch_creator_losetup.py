#!/usr/bin/env python3
"""Patch creator.py: detach loop devices before fsck.ext4 -E discard.

The fsck.ext4 -E discard tries to TRIM/discard free blocks, which fails if any
loop device is still attached to the image file. We detach them first.
"""
import re

path = '/usr/lib/python3.6/site-packages/pylorax/creator.py'
with open(path, 'r') as f:
    content = f.read()

# The losetup detach snippet to insert before each fsck call
detach_snippet = '''    # Detach any loop devices on this image so discard will work
    try:
        result = subprocess.run(["losetup", "-j", %(img)s], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
        for line in result.stdout.strip().split('\\n'):
            loop_dev = line.split(':')[0].strip()
            if loop_dev:
                subprocess.run(["losetup", "-d", loop_dev], stderr=subprocess.DEVNULL)
    except Exception:
        pass

'''

# Match each fsck block by the comment + fsck line
pattern = r'(    # Make sure free blocks are actually zeroed so it will compress\n)(    rc = execWithRedirect\("/usr/sbin/fsck.ext4", \["-y", "-f", "-E", "discard", (disk_img|rootfs_img)\]\))'

def replace_fsck(match):
    comment_line = match.group(1)
    fsck_line = match.group(2)
    img_var = match.group(3)
    return comment_line + detach_snippet % {'img': img_var} + fsck_line

new_content = re.sub(pattern, replace_fsck, content)

if new_content == content:
    print("ERROR: Could not find fsck blocks to patch")
else:
    # Count replacements
    count = len(re.findall(pattern, content))
    with open(path, 'w') as f:
        f.write(new_content)
    print(f"Patched {count} fsck occurrences in creator.py")
