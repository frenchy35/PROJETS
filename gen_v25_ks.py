#!/usr/bin/env python3
"""Generate v25 kickstart from v23 + validated extension files"""
import base64

# Read the validated extension files (copied from live machine after testing)
with open('extension_v25_validated.js') as f:
    EXTENSION_JS = f.read()

STYLESHEET_CSS = """.extension-systemMonitor-indicator-area {
    -grid-color: rgba(128,128,128,0.4);
    -cpu-total-color: #4e9a06;
    -mem-used-color: #2e76b0;
    -net-color: #e6a817;
    -disk-color: #c17d11;
}
"""

CLASSIC_CSS = """@import url("stylesheet.css");

.extension-systemMonitor-indicator-label {
    background-color: rgba(237,237,237,0.9);
    border: 1px solid #a1a1a1;
}
"""

# Read v23 and apply all changes
with open('almalive-v23.ks') as f:
    ks = f.read()

# 1. Comment
ks = ks.replace(
    '# v23: v22 + systemMonitor extension patched to show graphs directly in top bar (not in message tray)',
    '# v26: v25 + MemIndicator fix (MemAvailable from /proc/meminfo)')

# 2. Hostname
ks = ks.replace('echo "localhost" > /etc/hostname', 'echo "livecd-dga" > /etc/hostname')

# 3. Disable swap in livesys
old_swap = '''# enable swaps unless requested otherwise
swaps=$(blkid -t TYPE=swap -o device)
if ! strstr "$(cat /proc/cmdline)" noswap && [ -n "$swaps" ] ; then
  for s in $swaps ; do
    action "Enabling swap partition $s" swapon $s
  done
fi
if ! strstr "$(cat /proc/cmdline)" noswap && [ -f /run/initramfs/live/${livedir}/swap.img ] ; then
  action "Enabling swap file" swapon /run/initramfs/live/${livedir}/swap.img
fi'''
ks = ks.replace(old_swap, '# SWAP DISABLED on live CD (swap in RAM = pointless with toram)')

# 4. Remove zram
old_zram_start = '# zram swap (auto-sized: 50% RAM)'
old_zram_end = 'systemctl --no-reload enable zram.service 2>/dev/null || :'
start = ks.find(old_zram_start)
end = ks.find(old_zram_end)
if start > 0 and end > 0:
    end = end + len(old_zram_end)
    ks = ks[:start-1] + '\n# ZRAM disabled on live CD (compressed swap in RAM = pointless with toram)\n' + ks[end+1:]
    print(f"ZRAM removed: {start}-{end}")

# 5. Bump swappiness
ks = ks.replace('vm.swappiness=10', 'vm.swappiness=1')

# 6. Replace extension patch section with direct base64 writes
ext_b64 = base64.b64encode(EXTENSION_JS.encode()).decode()
css_b64 = base64.b64encode(STYLESHEET_CSS.encode()).decode()
classic_b64 = base64.b64encode(CLASSIC_CSS.encode()).decode()

new_ext = f'''# Write complete systemMonitor extension files (v25: all fixes baked in)
EXTDIR=/usr/share/gnome-shell/extensions/systemMonitor@gnome-shell-extensions.gcampax.github.com
echo '{ext_b64}' | base64 -d > $EXTDIR/extension.js
echo '{css_b64}' | base64 -d > $EXTDIR/stylesheet.css
echo '{classic_b64}' | base64 -d > $EXTDIR/classic.css
echo "EXTENSION_V24_OK"'''

start = ks.find('# Patch systemMonitor extension to show graphs directly in top bar (not message tray)')
end = ks.find('rm -f /tmp/patch-systemMonitor.py')
if start > 0 and end > 0:
    end = end + len('rm -f /tmp/patch-systemMonitor.py') + 1
    ks = ks[:start] + new_ext + ks[end:]
    print(f"Extension section replaced: {start}-{end}")
else:
    print(f"ERROR: ext section not found start={start} end={end}")

with open('almalive-v25.ks', 'w') as f:
    f.write(ks)

print(f"v25 kickstart: {len(ks)} bytes, {ks.count(chr(10))} lines")
print(f"ext_b64 length: {len(ext_b64)}")
