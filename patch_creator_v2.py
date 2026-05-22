#!/usr/bin/env python3
"""Patch creator.py: replace fsck -E discard with mount/zero-fill/fsck.

fsck.ext4 -E discard fails unpredictably on loop-backed files on XFS
(possibly a kernel timing issue). This replaces it with:
1. mount the image
2. fill free space with zeros (for compression)
3. delete the zero file
4. unmount
5. plain fsck -y -f (no discard)
"""
import re

path = '/usr/lib/python3.6/site-packages/pylorax/creator.py'
with open(path, 'r') as f:
    content = f.read()

zero_fill_template = '''    # Zero free blocks for better squashfs compression
    # Mount, fill with zeros, unmount — avoids fsck -E discard issues on XFS
    try:
        with Mount(%(img)s, opts="loop") as mnt_dir:
            subprocess.run(["dd", "if=/dev/zero", "of=" + joinpaths(mnt_dir, "ZERO"), "bs=1M"],
                           stderr=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
            os.unlink(joinpaths(mnt_dir, "ZERO"))
    except Exception:
        log.warning("Could not zero free blocks on %%s, compression may suffer", %(img)s)
    # Verify filesystem integrity (no -E discard)
    rc = execWithRedirect("/usr/sbin/fsck.ext4", ["-y", "-f", %(img)s])
'''

old_fsck = [
    # First occurrence: disk_img (make_squashfs)
    ('''    # Make sure free blocks are actually zeroed so it will compress
    rc = execWithRedirect("/usr/sbin/fsck.ext4", ["-y", "-f", "-E", "discard", disk_img])
    if rc != 0:
        log.error("Problem zeroing free blocks of %s", disk_img)
        return False''', 'disk_img'),

    # Second occurrence: rootfs_img (make_live_images)
    ('''    # Make sure free blocks are actually zeroed so it will compress
    rc = execWithRedirect("/usr/sbin/fsck.ext4", ["-y", "-f", "-E", "discard", rootfs_img])
    if rc != 0:
        log.error("Problem zeroing free blocks of %s", disk_img)
        return None''', 'rootfs_img'),
]

count = 0
for old_block, img_var in old_fsck:
    if old_block in content:
        new_block = zero_fill_template % {'img': img_var}
        # Keep the same error handling structure after the fsck call
        if img_var == 'disk_img':
            new_block += '''    if rc != 0:
        log.error("Filesystem check failed on %s", disk_img)
        return False'''
        else:
            new_block += '''    if rc != 0:
        log.error("Filesystem check failed on %s", disk_img)
        return None'''
        content = content.replace(old_block, new_block)
        count += 1

if count == 0:
    print("ERROR: Could not find fsck blocks to patch")
elif count < 2:
    print("WARNING: Only found %d of 2 fsck blocks" % count)
else:
    with open(path, 'w') as f:
        f.write(content)
    print(f"Patched {count} fsck occurrences — replaced -E discard with mount/zero-fill")
